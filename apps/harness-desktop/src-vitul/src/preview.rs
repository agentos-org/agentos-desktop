// A development preview owns one authenticated, loopback-only Harness host.
// The installed app still connects through AgentOS and never starts a child.
use std::{
    io::{BufRead, BufReader, Read},
    process::{Child, Command, Stdio},
    sync::{mpsc, Mutex},
    time::Duration,
};
use tauri::Manager;

struct Backend {
    child: Child,
    port: u16,
    token: String,
}

#[derive(Default)]
pub struct Preview(Mutex<Option<Backend>>);

#[tauri::command]
pub async fn preview_backend(app: tauri::AppHandle) -> Result<(u16, String), String> {
    if app.config().identifier != "com.litevar.agentosHarness.panelsPreview" {
        return Err("Preview host unavailable".into());
    }
    tauri::async_runtime::spawn_blocking(move || start(&app))
        .await
        .map_err(|e| e.to_string())?
}

fn start(app: &tauri::AppHandle) -> Result<(u16, String), String> {
    let state = app.state::<Preview>();
    let mut guard = state.0.lock().map_err(|e| e.to_string())?;
    if let Some(host) = guard.as_mut() {
        if host.child.try_wait().map_err(|e| e.to_string())?.is_none() {
            return Ok((host.port, host.token.clone()));
        }
    }
    let dir = app
        .path()
        .app_data_dir()
        .map_err(|e| e.to_string())?
        .join("harness");
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let server = app
        .path()
        .resource_dir()
        .map_err(|e| e.to_string())?
        .join("preview-host/bin/server");
    let mut random = [0u8; 32];
    std::fs::File::open("/dev/urandom")
        .and_then(|mut file| file.read_exact(&mut random))
        .map_err(|e| e.to_string())?;
    let token = random
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect::<String>();
    let mut child = Command::new(server)
        .current_dir(&dir)
        .env("HARNESS_DATA_DIR", &dir)
        .env("HARNESS_DESKTOP_PREVIEW", "1")
        .env("HARNESS_BEARER_TOKEN", &token)
        .env("HARNESS_HOST", "127.0.0.1")
        .env("AGENTOS_API_URL", "http://127.0.0.1:8888")
        .env("HARNESS_BACKEND", "agentos")
        .env("HARNESS_PORT", "0")
        .env("OPENAI_BASE_URL", "http://127.0.0.1:8888/modelkit/chat/v1")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .map_err(|e| format!("Could not start Harness: {e}"))?;
    let stdout = child.stdout.take().unwrap();
    let (send, recv) = mpsc::channel();
    std::thread::spawn(move || {
        for line in BufReader::new(stdout).lines().map_while(Result::ok) {
            if let Some(port) = line
                .strip_prefix("Harness host listening on 127.0.0.1:")
                .and_then(|tail| tail.split_whitespace().next())
                .and_then(|s| s.parse::<u16>().ok())
            {
                let _ = send.send(port);
            }
        }
    });
    let port = recv.recv_timeout(Duration::from_secs(30)).map_err(|e| {
        let _ = child.kill();
        let _ = child.wait();
        format!("Harness startup failed: {e}")
    })?;
    *guard = Some(Backend {
        child,
        port,
        token: token.clone(),
    });
    Ok((port, token))
}
