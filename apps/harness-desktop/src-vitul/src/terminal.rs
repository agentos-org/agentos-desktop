use portable_pty::{native_pty_system, ChildKiller, CommandBuilder, MasterPty, PtySize};
use std::{
    collections::HashMap,
    io::{Read, Write},
    path::PathBuf,
    sync::{Arc, Mutex},
};
use tauri::{ipc::Channel, State};

use crate::desktop_files::absolute_path;

#[derive(Default)]
pub struct Terminals(Mutex<HashMap<String, Arc<Terminal>>>);

struct Terminal {
    master: Mutex<Box<dyn MasterPty + Send>>,
    writer: Mutex<Box<dyn Write + Send>>,
    killer: Mutex<Option<Box<dyn ChildKiller + Send + Sync>>>,
}

impl Terminal {
    fn start(
        path: PathBuf,
        cols: u16,
        rows: u16,
        output: Channel<Option<Vec<u8>>>,
    ) -> Result<Self, String> {
        #[cfg(unix)]
        let mut command = {
            let mut shell =
                CommandBuilder::new(std::env::var_os("SHELL").unwrap_or_else(|| "/bin/sh".into()));
            shell.arg("-l");
            shell
        };
        #[cfg(windows)]
        let mut command = CommandBuilder::new("powershell.exe");
        command.cwd(path);
        command.env("TERM", "xterm-256color");
        Self::spawn(command, cols, rows, output)
    }

    fn spawn(
        command: CommandBuilder,
        cols: u16,
        rows: u16,
        output: Channel<Option<Vec<u8>>>,
    ) -> Result<Self, String> {
        let pair = native_pty_system()
            .openpty(size(cols, rows))
            .map_err(display)?;
        let mut reader = pair.master.try_clone_reader().map_err(display)?;
        let writer = pair.master.take_writer().map_err(display)?;
        let mut child = pair.slave.spawn_command(command).map_err(display)?;
        drop(pair.slave);
        let killer = child.clone_killer();
        let mut reader_killer = child.clone_killer();
        std::thread::spawn(move || {
            let mut buffer = [0; 16 * 1024];
            loop {
                match reader.read(&mut buffer) {
                    Ok(0) => break,
                    Ok(count) => {
                        if output.send(Some(buffer[..count].to_vec())).is_err() {
                            let _ = reader_killer.kill();
                            break;
                        }
                    }
                    Err(error) if error.kind() == std::io::ErrorKind::Interrupted => continue,
                    Err(_) => break,
                }
            }
            let _ = child.wait();
            let _ = output.send(None);
        });
        Ok(Self {
            master: Mutex::new(pair.master),
            writer: Mutex::new(writer),
            killer: Mutex::new(Some(killer)),
        })
    }

    fn close(&self) {
        if let Ok(mut killer) = self.killer.lock() {
            if let Some(mut child) = killer.take() {
                let _ = child.kill();
            }
        }
    }
}

impl Drop for Terminal {
    fn drop(&mut self) {
        self.close();
    }
}

fn size(cols: u16, rows: u16) -> PtySize {
    PtySize {
        cols: cols.clamp(1, 1000),
        rows: rows.clamp(1, 500),
        pixel_width: 0,
        pixel_height: 0,
    }
}

fn display(error: impl std::fmt::Display) -> String {
    error.to_string()
}

#[tauri::command]
pub async fn desktop_terminal_start(
    state: State<'_, Terminals>,
    id: String,
    path: String,
    cols: u16,
    rows: u16,
    output: Channel<Option<Vec<u8>>>,
) -> Result<(), String> {
    let terminal = tauri::async_runtime::spawn_blocking(move || {
        let path = absolute_path(&path)?;
        if !path.is_dir() {
            return Err("Terminal directory does not exist".into());
        }
        Terminal::start(path, cols, rows, output)
    })
    .await
    .map_err(display)??;
    let mut terminals = state.0.lock().map_err(display)?;
    if terminals.contains_key(&id) {
        return Err("Terminal already exists".into());
    }
    terminals.insert(id, Arc::new(terminal));
    Ok(())
}

#[tauri::command]
pub async fn desktop_terminal_write(
    state: State<'_, Terminals>,
    id: String,
    data: String,
) -> Result<(), String> {
    let terminal = state
        .0
        .lock()
        .map_err(display)?
        .get(&id)
        .cloned()
        .ok_or("Terminal has closed")?;
    tauri::async_runtime::spawn_blocking(move || {
        let mut writer = terminal.writer.lock().map_err(display)?;
        writer
            .write_all(data.as_bytes())
            .and_then(|()| writer.flush())
            .map_err(display)
    })
    .await
    .map_err(display)?
}

#[tauri::command]
pub fn desktop_terminal_resize(
    state: State<'_, Terminals>,
    id: String,
    cols: u16,
    rows: u16,
) -> Result<(), String> {
    let terminal = state
        .0
        .lock()
        .map_err(display)?
        .get(&id)
        .cloned()
        .ok_or("Terminal has closed")?;
    let result = terminal
        .master
        .lock()
        .map_err(display)?
        .resize(size(cols, rows))
        .map_err(display);
    result
}

#[tauri::command]
pub fn desktop_terminal_close(state: State<'_, Terminals>, id: String) -> Result<(), String> {
    if let Some(terminal) = state.0.lock().map_err(display)?.remove(&id) {
        terminal.close();
    }
    Ok(())
}

#[cfg(all(unix, test))]
mod tests {
    use super::*;
    use std::{sync::mpsc, time::Duration};

    #[test]
    fn independent_shells_receive_input_in_their_own_directories() {
        let first = tempfile::tempdir().unwrap();
        let second = tempfile::tempdir().unwrap();
        let start = |path: &std::path::Path| {
            let (sender, messages) = mpsc::channel();
            let output = Channel::new(move |body| {
                if let Ok(data) = body.deserialize::<Option<Vec<u8>>>() {
                    let _ = sender.send(data);
                }
                Ok(())
            });
            let mut command = CommandBuilder::new("/bin/sh");
            command.cwd(path);
            let shell = Terminal::spawn(command, 80, 24, output).unwrap();
            (shell, messages)
        };
        let first_path = dunce::canonicalize(first.path()).unwrap();
        let second_path = dunce::canonicalize(second.path()).unwrap();
        let (first_shell, first_output) = start(&first_path);
        let (second_shell, second_output) = start(&second_path);
        for (shell, messages, expected) in [
            (first_shell, first_output, first_path),
            (second_shell, second_output, second_path),
        ] {
            shell
                .writer
                .lock()
                .unwrap()
                .write_all(b"pwd\rexit\r")
                .unwrap();
            let mut output = Vec::new();
            while let Some(bytes) = messages.recv_timeout(Duration::from_secs(4)).unwrap() {
                output.extend(bytes);
            }
            assert!(String::from_utf8_lossy(&output).contains(expected.to_str().unwrap()));
        }
    }
}
