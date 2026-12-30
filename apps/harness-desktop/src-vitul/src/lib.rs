use std::sync::mpsc;
use std::{path::Path, process::Command};

use tauri::{
    menu::{Menu, MenuItem},
    tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent},
    Manager,
};
use tauri_plugin_dialog::DialogExt;

mod desktop_files;
mod preview;
mod terminal;

const TRAY_ID: &str = "harness";

#[cfg(target_os = "macos")]
fn set_dock_icon() {
    use objc2::{AllocAnyThread, MainThreadMarker};
    use objc2_app_kit::{NSApplication, NSImage};
    use objc2_foundation::{NSBundle, NSString};

    let Some(main_thread) = MainThreadMarker::new() else {
        return;
    };
    let Some(url) = NSBundle::mainBundle().URLForResource_withExtension(
        Some(&NSString::from_str("icon")),
        Some(&NSString::from_str("icns")),
    ) else {
        return;
    };
    if let Some(icon) = NSImage::initWithContentsOfURL(NSImage::alloc(), &url) {
        // Set the bundled icon directly so the Dock picks it up on launch.
        // SAFETY: The setter runs on the main thread and receives a non-null image.
        unsafe {
            NSApplication::sharedApplication(main_thread).setApplicationIconImage(Some(&icon))
        };
    }
}

fn show_main_window(app: &tauri::AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        if let Err(error) = (|| -> tauri::Result<()> {
            window.unminimize()?;
            window.show()?;
            window.set_focus()
        })() {
            eprintln!("failed to restore Harness window: {error}");
        }
    }
}

fn setup_tray(app: &tauri::App) -> tauri::Result<()> {
    let open = MenuItem::with_id(app, "open", "Open Harness", true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", "Quit Harness", true, None::<&str>)?;
    let menu = Menu::with_items(app, &[&open, &quit])?;
    let icon = app
        .default_window_icon()
        .ok_or_else(|| tauri::Error::AssetNotFound("Harness tray icon".into()))?;

    TrayIconBuilder::with_id(TRAY_ID)
        .icon(icon.clone())
        .tooltip("AgentOS Harness")
        .menu(&menu)
        .show_menu_on_left_click(cfg!(target_os = "macos"))
        .on_menu_event(|app, event| match event.id.as_ref() {
            "open" => show_main_window(app),
            "quit" => app.exit(0),
            _ => {}
        })
        .on_tray_icon_event(|tray, event| {
            if !cfg!(target_os = "macos")
                && matches!(
                    event,
                    TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        ..
                    }
                )
            {
                show_main_window(tray.app_handle());
            }
        })
        .build(app)?;
    Ok(())
}

#[tauri::command]
async fn pick_workspace_directory(app: tauri::AppHandle) -> Result<Option<String>, String> {
    let (sender, receiver) = mpsc::channel();
    app.dialog().file().pick_folder(move |folder| {
        let folder = folder
            .map(|file_path| {
                file_path
                    .into_path()
                    .map(|path| path.to_string_lossy().into_owned())
                    .map_err(|error| error.to_string())
            })
            .transpose();
        let _ = sender.send(folder);
    });
    let received = tauri::async_runtime::spawn_blocking(move || receiver.recv())
        .await
        .map_err(|error| error.to_string())?
        .map_err(|error| error.to_string())?;
    received
}

#[tauri::command]
fn open_workspace_directory(path: String) -> Result<(), String> {
    let directory = Path::new(&path);
    if !directory.is_dir() {
        return Err("Workspace folder is unavailable".into());
    }
    let canonical = directory
        .canonicalize()
        .map_err(|error| format!("Could not resolve workspace folder: {error}"))?;

    #[cfg(target_os = "macos")]
    let mut command = {
        let mut command = Command::new("open");
        command.arg(&canonical);
        command
    };
    #[cfg(target_os = "windows")]
    let mut command = {
        let mut command = Command::new("explorer");
        command.arg(&canonical);
        command
    };
    #[cfg(all(unix, not(target_os = "macos")))]
    let mut command = {
        let mut command = Command::new("xdg-open");
        command.arg(&canonical);
        command
    };

    command
        .spawn()
        .map(|_| ())
        .map_err(|error| format!("Could not open workspace folder: {error}"))
}

#[tauri::command]
fn open_external_url(url: String) -> Result<(), String> {
    let url = tauri::Url::parse(&url).map_err(|error| error.to_string())?;
    if !matches!(url.scheme(), "http" | "https" | "mailto") {
        return Err("Unsupported external link".into());
    }
    #[cfg(target_os = "macos")]
    let mut command = Command::new("open");
    #[cfg(target_os = "windows")]
    let mut command = {
        let mut command = Command::new("rundll32.exe");
        command.arg("url.dll,FileProtocolHandler");
        command
    };
    #[cfg(all(unix, not(target_os = "macos")))]
    let mut command = Command::new("xdg-open");
    command.arg(url.as_str()).status()
        .map_err(|error| format!("Could not open external link: {error}"))?
        .success().then_some(())
        .ok_or_else(|| "Could not open external link".into())
}

/// Append bounded, rotating diagnostics in the native app log directory.
#[tauri::command]
fn log_steering_decision(app: tauri::AppHandle, entry: String) -> Result<(), String> {
    use std::io::Write;
    static LOG_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let _guard = LOG_LOCK.lock().map_err(|error| error.to_string())?;
    let directory = app.path().app_log_dir().map_err(|error| error.to_string())?;
    std::fs::create_dir_all(&directory).map_err(|error| error.to_string())?;
    let file = directory.join("steering-decisions.jsonl");
    if std::fs::metadata(&file).map(|meta| meta.len() >= 5 * 1024 * 1024).unwrap_or(false) {
        let previous = directory.join("steering-decisions.previous.jsonl");
        if previous.exists() {
            std::fs::remove_file(&previous).map_err(|error| error.to_string())?;
        }
        std::fs::rename(&file, previous).map_err(|error| error.to_string())?;
    }
    let mut output = std::fs::OpenOptions::new().create(true).append(true)
        .open(file).map_err(|error| error.to_string())?;
    writeln!(output, "{}", entry.replace(['\r', '\n'], ""))
        .map_err(|error| error.to_string())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _, _| {
            show_main_window(app);
        }))
        .plugin(tauri_plugin_dialog::init())
        .manage(desktop_files::FileOperations::default())
        .manage(terminal::Terminals::default())
        .manage(preview::Preview::default())
        .invoke_handler(tauri::generate_handler![
            preview::preview_backend,
            pick_workspace_directory,
            open_workspace_directory,
            open_external_url,
            log_steering_decision,
            desktop_files::desktop_home,
            desktop_files::desktop_list_files,
            desktop_files::desktop_reveal_path,
            desktop_files::desktop_media_asset,
            desktop_files::desktop_preview_file,
            desktop_files::desktop_open_file,
            desktop_files::desktop_mutate_files,
            terminal::desktop_terminal_start,
            terminal::desktop_terminal_write,
            terminal::desktop_terminal_resize,
            terminal::desktop_terminal_close,
        ])
        .setup(|app| {
            #[cfg(not(target_os = "macos"))]
            if let Some(window) = app.get_webview_window("main") {
                window.set_decorations(false)?;
            }
            // Keep normal close behavior if the tray could not be created.
            if let Err(error) = setup_tray(app) {
                eprintln!("failed to create Harness tray: {error}");
            }
            Ok(())
        })
        .on_window_event(|window, event| {
            if window.label() == "main" {
                if let tauri::WindowEvent::CloseRequested { api, .. } = event {
                    // Hide rather than destroy the webview, keeping its session alive.
                    if window.app_handle().tray_by_id(TRAY_ID).is_some() {
                        match window.hide() {
                            Ok(()) => api.prevent_close(),
                            Err(error) => eprintln!("failed to hide Harness window: {error}"),
                        }
                    }
                }
            }
        })
        .build(tauri::generate_context!())
        .expect("failed to build Harness desktop application")
        .run(|app, event| {
            #[cfg(target_os = "macos")]
            match event {
                tauri::RunEvent::Ready => set_dock_icon(),
                tauri::RunEvent::Reopen { .. } => show_main_window(app),
                _ => {}
            }
            #[cfg(not(target_os = "macos"))]
            let _ = (app, event);
        });
}
