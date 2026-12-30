//! AppKit connection for the headless example. A real UI should reuse its
//! existing subscription and pass the current token to the native backend.

use std::{env, error::Error, time::Duration};

use crate::callback::SessionKey;
use reqwest::{Client, Url};
use serde_json::{json, Value};

type Result<T> = std::result::Result<T, Box<dyn Error + Send + Sync>>;

pub async fn run(port: u16, keys: SessionKey) {
    loop {
        if let Err(error) = subscribe_once(port, &keys).await {
            eprintln!("AgentOS AppKit subscription: {error}");
        }
        *keys.write().await = None;
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
}

async fn subscribe_once(port: u16, keys: &SessionKey) -> Result<()> {
    let base = env::var("AGENTOS_API_URL").unwrap_or_else(|_| "http://127.0.0.1:8888".into());
    let url = Url::parse(&base)?;
    if url.scheme() != "http"
        || url.host_str() != Some("127.0.0.1")
        || !url.username().is_empty()
        || url.password().is_some()
        || url.path() != "/"
        || url.query().is_some()
        || url.fragment().is_some()
    {
        return Err("AppKit must be a direct local HTTP endpoint".into());
    }
    let client = Client::builder()
        .no_proxy()
        .redirect(reqwest::redirect::Policy::none())
        .connect_timeout(Duration::from_secs(3))
        .build()?;
    let registration: Value = client
        .post(url.join("/appkit/register")?)
        .timeout(Duration::from_secs(5))
        .json(&json!({"bundleId":"com.example.vitul"}))
        .send()
        .await?
        .error_for_status()?
        .json()
        .await?;
    let token = registration["token"]
        .as_str()
        .ok_or("missing AppKit token")?;
    let mut response = tokio::time::timeout(
        Duration::from_secs(5),
        client
            .get(url.join("/appkit/subscribe")?)
            .bearer_auth(token)
            .send(),
    )
    .await??
    .error_for_status()?;

    // Only publish a token after the server has actually established this
    // subscription. Bound the welcome event while waiting for it.
    tokio::time::timeout(Duration::from_secs(5), async {
        let mut buffer = Vec::new();
        loop {
            let chunk = response
                .chunk()
                .await?
                .ok_or("subscription ended before welcome")?;
            buffer.extend_from_slice(&chunk);
            if buffer.len() > 64 * 1024 {
                return Err("invalid AppKit welcome".into());
            }
            if let Some(end) = buffer.windows(2).position(|pair| pair == b"\n\n") {
                let event = std::str::from_utf8(&buffer[..end])?;
                if event.lines().any(|line| line == "event: welcome") {
                    return Ok::<(), Box<dyn Error + Send + Sync>>(());
                }
                buffer.drain(..end + 2);
            }
        }
    })
    .await??;
    let mut random = [0u8; 32];
    getrandom::getrandom(&mut random)?;
    let key: String = random.iter().map(|v| format!("{v:02x}")).collect();
    *keys.write().await = Some(key.clone());
    client.post(url.join("/appkit/opentool/register")?)
        .bearer_auth(token)
        .timeout(Duration::from_secs(15))
        .json(&json!({
            "bundleId": "com.example.vitul", "name": "Vitul Example", "version": "0.1.0",
            "port": port, "callbackKey": key,
            "rpc": {"protocol": "opentool", "version": 2, "basePath": "/opentool", "discovery": "runtime"}
        }))
        .send().await?.error_for_status()?;
    while response.chunk().await?.is_some() {}
    Ok(())
}
