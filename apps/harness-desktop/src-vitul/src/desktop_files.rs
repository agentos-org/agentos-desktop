use base64::{engine::general_purpose::STANDARD, Engine};
use serde::{Deserialize, Serialize};
#[cfg(unix)]
use std::process::Command;
use std::{
    fs::{self, File, Metadata, OpenOptions},
    io::{self, Read},
    path::{Component, Path, PathBuf},
    sync::Mutex,
};
use tauri::{AppHandle, Manager};

type Result<T> = std::result::Result<T, String>;

fn display(error: impl std::fmt::Display) -> String {
    error.to_string()
}

fn home() -> Result<PathBuf> {
    dirs::home_dir().ok_or_else(|| "Home directory is unavailable".into())
}

pub fn absolute_path(path: &str) -> Result<PathBuf> {
    let path = if path == "~" {
        home()?
    } else if let Some(relative) = path.strip_prefix("~/").or_else(|| path.strip_prefix("~\\")) {
        home()?.join(relative)
    } else {
        PathBuf::from(path)
    };
    if !path.is_absolute() {
        return Err("An absolute path is required".into());
    }
    Ok(path)
}

fn path_string(path: &Path) -> Result<String> {
    path.to_str()
        .map(str::to_owned)
        .ok_or_else(|| "The path cannot be represented in Unicode".into())
}

fn canonical(path: &Path) -> Result<PathBuf> {
    dunce::canonicalize(path).map_err(display)
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Entry {
    path: String,
    name: String,
    directory: bool,
    size: u64,
    modified_ms: Option<u64>,
}

#[derive(Serialize)]
pub struct Directory {
    path: String,
    parent: Option<String>,
    entries: Vec<Entry>,
}

#[tauri::command]
pub fn desktop_home() -> Result<String> {
    path_string(&home()?)
}

#[tauri::command]
pub async fn desktop_list_files(path: String, hidden: bool) -> Result<Directory> {
    tauri::async_runtime::spawn_blocking(move || {
        let path = canonical(&absolute_path(&path)?)?;
        let mut entries = Vec::new();
        for item in fs::read_dir(&path).map_err(display)? {
            let Ok(item) = item else { continue };
            let Ok(item_path) = path_string(&item.path()) else {
                continue;
            };
            let Some(name) = item.file_name().into_string().ok() else {
                continue;
            };
            if !hidden && name.starts_with('.') {
                continue;
            }
            let metadata = fs::metadata(item.path()).or_else(|_| fs::symlink_metadata(item.path()));
            let Ok(metadata) = metadata else { continue };
            entries.push(Entry {
                path: item_path,
                name,
                directory: metadata.is_dir(),
                size: metadata.len(),
                modified_ms: metadata
                    .modified()
                    .ok()
                    .and_then(|time| time.duration_since(std::time::UNIX_EPOCH).ok())
                    .map(|duration| duration.as_millis() as u64),
            });
        }
        entries.sort_by_cached_key(|entry| {
            (
                !entry.directory,
                entry.name.to_lowercase(),
                entry.name.clone(),
            )
        });
        Ok(Directory {
            path: path_string(&path)?,
            parent: path.parent().map(path_string).transpose()?,
            entries,
        })
    })
    .await
    .map_err(display)?
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Location {
    path: String,
    directory: bool,
    parent: Option<String>,
}

/// Relative requests resolve within the current workspace or home. The file
/// browser can also reveal an explicit absolute path.
#[tauri::command]
pub async fn desktop_reveal_path(
    path: String,
    roots: Vec<String>,
    allow_absolute: Option<bool>,
) -> Result<Location> {
    tauri::async_runtime::spawn_blocking(move || {
        let mut roots = roots
            .iter()
            .filter_map(|value| absolute_path(value).and_then(|path| canonical(&path)).ok());
        let root = roots.next().ok_or("The workspace folder is unavailable")?;
        let candidate = Path::new(&path);
        let explicit = candidate.is_absolute()
            || path == "~"
            || path.starts_with("~/")
            || path.starts_with("~\\");
        let location = if explicit {
            canonical(&absolute_path(&path)?)?
        } else {
            canonical(&root.join(candidate))?
        };
        if !(explicit && allow_absolute == Some(true))
            && !location.starts_with(&root)
            && !roots.any(|root| location.starts_with(root))
        {
            return Err("The requested path is outside the current workspace".into());
        }
        let metadata = fs::metadata(&location).map_err(display)?;
        if !metadata.is_dir() && !metadata.is_file() {
            return Err("Unsupported file type".into());
        }
        Ok(Location {
            path: path_string(&location)?,
            directory: metadata.is_dir(),
            parent: location.parent().map(path_string).transpose()?,
        })
    })
    .await
    .map_err(display)?
}

#[derive(Serialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum Preview {
    Text { content: String, truncated: bool },
    Media { mime: &'static str, base64: String },
    Unsupported { size: u64 },
}

fn preview_media(path: &Path) -> Option<&'static str> {
    Some(
        match path.extension()?.to_str()?.to_ascii_lowercase().as_str() {
            "png" => "image/png",
            "jpg" | "jpeg" => "image/jpeg",
            "gif" => "image/gif",
            "webp" => "image/webp",
            "svg" => "image/svg+xml",
            "bmp" => "image/bmp",
            "avif" => "image/avif",
            "ico" => "image/x-icon",
            "pdf" => "application/pdf",
            "mp3" => "audio/mpeg",
            "wav" => "audio/wav",
            "m4a" => "audio/mp4",
            "ogg" => "audio/ogg",
            "mp4" | "m4v" => "video/mp4",
            "webm" => "video/webm",
            "mov" => "video/quicktime",
            "mkv" => "video/x-matroska",
            "avi" => "video/x-msvideo",
            "ogv" => "video/ogg",
            "wmv" => "video/x-ms-wmv",
            "heic" => "image/heic",
            "heif" => "image/heif",
            "tif" | "tiff" => "image/tiff",
            _ => return None,
        },
    )
}

#[cfg(target_os = "macos")]
fn thumbnail_png(path: &Path, video: bool) -> Option<String> {
    use std::ffi::{c_char, CStr, CString};
    extern "C" {
        fn harness_media_thumbnail(path: *const c_char, video: bool) -> *mut c_char;
    }
    let name = CString::new(path.to_str()?).ok()?;
    // The synchronous bridge returns a strdup-owned base64 string or null.
    unsafe {
        let ptr = harness_media_thumbnail(name.as_ptr(), video);
        if ptr.is_null() {
            return None;
        }
        let png = CStr::from_ptr(ptr).to_string_lossy().into_owned();
        libc::free(ptr.cast());
        Some(format!("data:image/png;base64,{png}"))
    }
}

// Grant access only to individual raster images and videos. The asset
// protocol handles range requests without copying entire movies over IPC.
#[tauri::command]
pub async fn desktop_media_asset(
    app: AppHandle,
    path: String,
    thumbnail: Option<bool>,
) -> Result<String> {
    tauri::async_runtime::spawn_blocking(move || {
        let file = canonical(&absolute_path(&path)?)?;
        let mime = preview_media(&file).unwrap_or_default();
        if !file.is_file()
            || mime == "image/svg+xml"
            || !(mime.starts_with("image/") || mime.starts_with("video/"))
        {
            return Err("Unsupported media file".into());
        }
        if thumbnail == Some(true) {
            #[cfg(target_os = "macos")]
            if let Some(data) = thumbnail_png(&file, mime.starts_with("video/")) {
                return Ok(data);
            }
        }
        app.asset_protocol_scope()
            .allow_file(&file)
            .map_err(display)?;
        path_string(&file)
    })
    .await
    .map_err(display)?
}

#[tauri::command]
pub async fn desktop_preview_file(path: String) -> Result<Preview> {
    const MEDIA_LIMIT: u64 = 16 * 1024 * 1024;
    const TEXT_LIMIT: u64 = 256 * 1024;
    tauri::async_runtime::spawn_blocking(move || {
        let path = canonical(&absolute_path(&path)?)?;
        let metadata = fs::metadata(&path).map_err(display)?;
        if !metadata.is_file() {
            return Err("Only regular files can be previewed".into());
        }
        let size = metadata.len();
        let mime = preview_media(&path);
        if mime.is_some() && size > MEDIA_LIMIT {
            return Ok(Preview::Unsupported { size });
        }
        let limit = if mime.is_some() {
            MEDIA_LIMIT
        } else {
            TEXT_LIMIT
        };
        let mut data = Vec::new();
        File::open(&path)
            .map_err(display)?
            .take(limit + 1)
            .read_to_end(&mut data)
            .map_err(display)?;
        let truncated = data.len() as u64 > limit;
        if let Some(mime) = mime {
            if truncated {
                return Ok(Preview::Unsupported { size });
            }
            return Ok(Preview::Media {
                mime,
                base64: STANDARD.encode(&data),
            });
        }
        data.truncate(limit as usize);
        if data.contains(&0) {
            return Ok(Preview::Unsupported { size });
        }
        let text = match std::str::from_utf8(&data) {
            Ok(text) => text,
            Err(error) if truncated && error.error_len().is_none() => {
                std::str::from_utf8(&data[..error.valid_up_to()]).map_err(display)?
            }
            Err(_) => return Ok(Preview::Unsupported { size }),
        };
        Ok(Preview::Text {
            content: text.trim_start_matches('\u{feff}').to_owned(),
            truncated,
        })
    })
    .await
    .map_err(display)?
}

#[tauri::command]
pub async fn desktop_open_file(path: String) -> Result<()> {
    tauri::async_runtime::spawn_blocking(move || {
        let path = canonical(&absolute_path(&path)?)?;
        if !path.is_file() {
            return Err("Only regular files can be opened".into());
        }
        open_in_default_app(&path)
    })
    .await
    .map_err(display)?
}

#[cfg(unix)]
fn open_in_default_app(path: &Path) -> Result<()> {
    #[cfg(target_os = "macos")]
    let mut command = Command::new("open");
    #[cfg(not(target_os = "macos"))]
    let mut command = Command::new("xdg-open");
    let status = command.arg(path).status().map_err(display)?;
    if status.success() {
        Ok(())
    } else {
        Err("Could not open the file with its default application".into())
    }
}

#[cfg(windows)]
fn open_in_default_app(path: &Path) -> Result<()> {
    use std::{ffi::c_void, os::windows::ffi::OsStrExt, ptr::null};
    #[link(name = "shell32")]
    extern "system" {
        fn ShellExecuteW(
            window: *const c_void,
            operation: *const u16,
            file: *const u16,
            parameters: *const u16,
            directory: *const u16,
            show: i32,
        ) -> isize;
    }
    let path: Vec<_> = path.as_os_str().encode_wide().chain(Some(0)).collect();
    // The path is a null-terminated UTF-16 string and the optional parameters are null.
    let status = unsafe { ShellExecuteW(null(), null(), path.as_ptr(), null(), null(), 1) };
    if status > 32 {
        Ok(())
    } else {
        Err(format!(
            "Could not open the file with its default application ({status})"
        ))
    }
}

// Rename without replacing an object created by another program in the meantime.
fn rename_new(from: &Path, to: &Path) -> io::Result<()> {
    #[cfg(unix)]
    {
        use std::{ffi::CString, os::unix::ffi::OsStrExt};
        let from = CString::new(from.as_os_str().as_bytes())?;
        let to = CString::new(to.as_os_str().as_bytes())?;
        // Both pointers refer to live, null-terminated paths.
        #[cfg(target_os = "macos")]
        let status = unsafe { libc::renamex_np(from.as_ptr(), to.as_ptr(), libc::RENAME_EXCL) };
        #[cfg(target_os = "linux")]
        let status = unsafe {
            libc::renameat2(
                libc::AT_FDCWD,
                from.as_ptr(),
                libc::AT_FDCWD,
                to.as_ptr(),
                libc::RENAME_NOREPLACE,
            )
        };
        if status == 0 {
            Ok(())
        } else {
            Err(io::Error::last_os_error())
        }
    }
    #[cfg(windows)]
    {
        use std::os::windows::ffi::OsStrExt;
        #[link(name = "kernel32")]
        extern "system" {
            fn MoveFileW(from: *const u16, to: *const u16) -> i32;
        }
        let from: Vec<_> = from.as_os_str().encode_wide().chain(Some(0)).collect();
        let to: Vec<_> = to.as_os_str().encode_wide().chain(Some(0)).collect();
        // Both pointers refer to live, null-terminated UTF-16 paths.
        if unsafe { MoveFileW(from.as_ptr(), to.as_ptr()) } == 0 {
            Err(io::Error::last_os_error())
        } else {
            Ok(())
        }
    }
}

fn copy_tree(from: &Path, to: &Path) -> io::Result<()> {
    let metadata = fs::symlink_metadata(from)?;
    if metadata.is_symlink() {
        let target = fs::read_link(from)?;
        #[cfg(unix)]
        return std::os::unix::fs::symlink(target, to);
        #[cfg(windows)]
        return if from.is_dir() {
            std::os::windows::fs::symlink_dir(target, to)
        } else {
            std::os::windows::fs::symlink_file(target, to)
        };
    }
    if metadata.is_dir() {
        fs::create_dir(to)?;
        for item in fs::read_dir(from)? {
            let item = item?;
            copy_tree(&item.path(), &to.join(item.file_name()))?;
        }
        fs::set_permissions(to, metadata.permissions())?;
    } else if metadata.is_file() {
        fs::copy(from, to)?;
    } else {
        return Err(io::Error::other("Unsupported special file"));
    }
    Ok(())
}

fn transfer(from: &Path, to: &Path, moving: bool) -> Result<()> {
    let parent = to.parent().ok_or("Missing destination directory")?;
    let directory = fs::symlink_metadata(from).map_err(display)?.is_dir();
    if directory && canonical(parent)?.starts_with(canonical(from)?) {
        return Err("Cannot place a directory inside itself".into());
    }
    if moving {
        match rename_new(from, to) {
            Ok(()) => return Ok(()),
            Err(error) if error.kind() == io::ErrorKind::CrossesDevices => {}
            Err(error) => return Err(display(error)),
        }
    }
    let stage = tempfile::Builder::new()
        .prefix(".harness-copy-")
        .tempdir_in(parent)
        .map_err(display)?;
    let staged = stage.path().join("item");
    copy_tree(from, &staged).map_err(display)?;
    rename_new(&staged, to).map_err(display)?;
    if moving {
        let removed = if directory {
            fs::remove_dir_all(from)
        } else {
            fs::remove_file(from)
        };
        removed.map_err(|error| {
            format!(
                "Copied to {}, but could not remove the source: {error}",
                to.display()
            )
        })?;
    }
    Ok(())
}

fn unused_name(path: &Path) -> Result<PathBuf> {
    let stem = path
        .file_stem()
        .ok_or("Missing file name")?
        .to_string_lossy();
    let extension = path
        .extension()
        .map(|part| format!(".{}", part.to_string_lossy()))
        .unwrap_or_default();
    for number in 0..10_000 {
        let candidate = if number == 0 {
            path.to_owned()
        } else {
            path.with_file_name(format!("{stem} ({number}){extension}"))
        };
        match fs::symlink_metadata(&candidate) {
            Ok(_) => {}
            Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(candidate),
            Err(error) => return Err(display(error)),
        }
    }
    Err("Could not find an unused name".into())
}

fn safe_name(name: &str) -> Result<&str> {
    let mut parts = Path::new(name).components();
    if !name.contains(['/', '\\'])
        && matches!(parts.next(), Some(Component::Normal(_)))
        && parts.next().is_none()
    {
        Ok(name)
    } else {
        Err("Enter a single file or folder name".into())
    }
}

fn trash_path(path: &Path) -> Result<Option<Undo>> {
    #[cfg(target_os = "macos")]
    {
        use objc2_foundation::{NSFileManager, NSString, NSURL};
        let url = NSURL::fileURLWithPath(&NSString::from_str(&path_string(path)?));
        let mut trashed = None;
        NSFileManager::defaultManager()
            .trashItemAtURL_resultingItemURL_error(&url, Some(&mut trashed))
            .map_err(display)?;
        Ok(trashed
            .and_then(|url| url.path())
            .and_then(|path_in_trash| {
                Undo::record(
                    PathBuf::from(path_in_trash.to_string()),
                    Some(path.to_owned()),
                )
            }))
    }
    #[cfg(not(target_os = "macos"))]
    {
        let previous = trash::os_limited::list().ok();
        trash::delete(path).map_err(display)?;
        let Some(previous) = previous else {
            return Ok(None);
        };
        let mut matches = trash::os_limited::list()
            .unwrap_or_default()
            .into_iter()
            .filter(|item| item.original_path() == path && !previous.contains(item));
        let item = matches.next();
        Ok(item.filter(|_| matches.next().is_none()).map(Undo::Trash))
    }
}

#[derive(Default)]
pub struct FileOperations(Mutex<Vec<Vec<Undo>>>);

enum Undo {
    Transfer {
        path: PathBuf,
        original: Option<PathBuf>,
        metadata: Metadata,
    },
    #[cfg(not(target_os = "macos"))]
    Trash(trash::TrashItem),
}

impl Undo {
    fn record(path: PathBuf, original: Option<PathBuf>) -> Option<Self> {
        let metadata = fs::symlink_metadata(&path).ok()?;
        Some(Self::Transfer {
            path,
            original,
            metadata,
        })
    }

    fn apply(&self) -> Result<()> {
        match self {
            Self::Transfer {
                path,
                original,
                metadata,
            } => {
                let current = fs::symlink_metadata(path).map_err(display)?;
                #[cfg(unix)]
                {
                    use std::os::unix::fs::MetadataExt;
                    if current.ino() != metadata.ino() || current.dev() != metadata.dev() {
                        return Err("The item has been replaced since the operation".into());
                    }
                }
                #[cfg(windows)]
                if current.created().ok() != metadata.created().ok() {
                    return Err("The item has been replaced since the operation".into());
                }
                if let Some(original) = original {
                    transfer(path, original, true)
                } else {
                    trash_path(path).map(|_| ())
                }
            }
            #[cfg(not(target_os = "macos"))]
            Self::Trash(item) => trash::os_limited::restore_all([item.clone()]).map_err(display),
        }
    }
}

#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "camelCase")]
pub enum FileOperation {
    Copy {
        paths: Vec<String>,
        directory: String,
    },
    Move {
        paths: Vec<String>,
        directory: String,
    },
    Create {
        directory: String,
        name: String,
        folder: bool,
    },
    Rename {
        path: String,
        name: String,
    },
    Trash {
        paths: Vec<String>,
    },
    Undo,
}

#[derive(Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Mutation {
    paths: Vec<String>,
    errors: Vec<String>,
    failed_sources: Vec<String>,
    can_undo: bool,
}

#[tauri::command]
pub async fn desktop_mutate_files(app: AppHandle, operation: FileOperation) -> Result<Mutation> {
    tauri::async_runtime::spawn_blocking(move || {
        let state = app.state::<FileOperations>();
        let mut history = state.0.lock().map_err(display)?;
        let mut result = Mutation::default();
        let mut undo = Vec::new();
        let moving = matches!(&operation, FileOperation::Move { .. });
        let mut apply =
            |source: String,
             operation: &mut dyn FnMut(&Path) -> Result<(PathBuf, Option<Undo>)>| {
                match absolute_path(&source).and_then(|path| operation(&path)) {
                    Ok((path, action)) => {
                        if let Ok(path) = path_string(&path) {
                            result.paths.push(path);
                        }
                        undo.extend(action);
                    }
                    Err(error) => {
                        result.errors.push(format!("{source}: {error}"));
                        result.failed_sources.push(source);
                    }
                }
            };
        match operation {
            FileOperation::Undo => {
                if let Some(actions) = history.pop() {
                    let mut failed = Vec::new();
                    for action in actions.into_iter().rev() {
                        if let Err(error) = action.apply() {
                            result.errors.push(error);
                            failed.push(action);
                        }
                    }
                    if !failed.is_empty() {
                        history.push(failed.into_iter().rev().collect());
                    }
                }
            }
            FileOperation::Create {
                directory,
                name,
                folder,
            } => apply(directory, &mut |directory| {
                let path = canonical(directory)?.join(safe_name(&name)?);
                if folder {
                    fs::create_dir(&path).map_err(display)?;
                } else {
                    OpenOptions::new()
                        .write(true)
                        .create_new(true)
                        .open(&path)
                        .map_err(display)?;
                }
                Ok((path.clone(), Undo::record(path, None)))
            }),
            FileOperation::Rename { path, name } => apply(path, &mut |from| {
                let destination = from
                    .parent()
                    .ok_or("Cannot rename the root")?
                    .join(safe_name(&name)?);
                if from == destination {
                    return Ok((destination, None));
                }
                rename_new(from, &destination).map_err(display)?;
                Ok((
                    destination.clone(),
                    Undo::record(destination, Some(from.to_owned())),
                ))
            }),
            FileOperation::Trash { paths } => {
                for path in paths {
                    apply(path, &mut |from| Ok((from.to_owned(), trash_path(from)?)));
                }
            }
            FileOperation::Copy { paths, directory } | FileOperation::Move { paths, directory } => {
                let directory = canonical(&absolute_path(&directory)?)?;
                for path in paths {
                    apply(path, &mut |from| {
                        let name = from.file_name().ok_or("Cannot transfer the root")?;
                        let target = directory.join(name);
                        if moving
                            && from
                                .parent()
                                .and_then(|parent| canonical(parent).ok())
                                .as_ref()
                                == Some(&directory)
                        {
                            return Ok((target, None));
                        }
                        let target = unused_name(&target)?;
                        transfer(from, &target, moving)?;
                        Ok((
                            target.clone(),
                            Undo::record(target, moving.then(|| from.to_owned())),
                        ))
                    });
                }
            }
        }
        if !undo.is_empty() {
            if history.len() >= 40 {
                history.remove(0);
            }
            history.push(undo);
        }
        result.can_undo = !history.is_empty();
        Ok(result)
    })
    .await
    .map_err(display)?
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(target_os = "macos")]
    #[test]
    fn thumbnails_downsample_images_and_reject_broken_files() {
        let folder = tempfile::tempdir().unwrap();
        let image = folder.path().join("sample.png");
        fs::write(&image, include_bytes!("../icons/128x128@2x.png")).unwrap();
        let url = thumbnail_png(&image, false).unwrap();
        let bytes = STANDARD.decode(url.strip_prefix("data:image/png;base64,").unwrap()).unwrap();
        let width = u32::from_be_bytes(bytes[16..20].try_into().unwrap());
        assert!((1..=192).contains(&width));
        fs::write(&image, "not an image").unwrap();
        assert!(thumbnail_png(&image, false).is_none());
    }

    #[test]
    fn transfers_preserve_existing_files_and_can_restore_moves() {
        let folder = tempfile::tempdir().unwrap();
        let from = folder.path().join("source.txt");
        let occupied = folder.path().join("destination.txt");
        fs::write(&from, "source").unwrap();
        fs::write(&occupied, "existing").unwrap();
        assert!(transfer(&from, &occupied, false).is_err());
        assert_eq!(fs::read_to_string(&occupied).unwrap(), "existing");
        let target = unused_name(&occupied).unwrap();
        transfer(&from, &target, true).unwrap();
        assert!(!from.exists());
        Undo::record(target.clone(), Some(from.clone()))
            .unwrap()
            .apply()
            .unwrap();
        assert!(!target.exists());
        assert_eq!(fs::read_to_string(from).unwrap(), "source");
    }

    #[test]
    fn automatic_reveal_rejects_paths_outside_its_roots() {
        let folder = tempfile::tempdir().unwrap();
        let root = folder.path().join("workspace");
        fs::create_dir(&root).unwrap();
        fs::write(root.join("README.md"), "workspace").unwrap();
        fs::write(folder.path().join("outside.txt"), "outside").unwrap();
        let roots = vec![path_string(&root).unwrap()];
        let inside = tauri::async_runtime::block_on(desktop_reveal_path(
            "README.md".into(),
            roots.clone(),
            None,
        ))
        .unwrap();
        assert!(!inside.directory);
        assert!(tauri::async_runtime::block_on(desktop_reveal_path(
            "../outside.txt".into(),
            roots.clone(),
            None,
        ))
        .is_err());
        let explicit = path_string(&folder.path().join("outside.txt")).unwrap();
        assert!(tauri::async_runtime::block_on(desktop_reveal_path(
            explicit,
            roots.clone(),
            Some(true)
        ))
        .is_ok());
        #[cfg(unix)]
        {
            std::os::unix::fs::symlink(folder.path().join("outside.txt"), root.join("link"))
                .unwrap();
            assert!(tauri::async_runtime::block_on(desktop_reveal_path(
                "link".into(),
                roots,
                Some(true)
            ))
            .is_err());
        }
    }
}
