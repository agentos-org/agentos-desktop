mod appkit;
mod callback;

use async_trait::async_trait;
use opentool_rust::{OpenToolServer, Tool, ToolError};
use serde_json::{json, Value};
use std::sync::Arc;

// A UI command and the OpenTool adapter can both use this same object.
struct ExampleBusiness;

impl ExampleBusiness {
    fn greet(&self, name: &str) -> String {
        format!("Hello, {name}!")
    }
}

// The UI and OpenTool endpoint can share the same business object.
#[derive(Clone)]
struct ExampleTool(Arc<ExampleBusiness>);

#[async_trait]
impl Tool for ExampleTool {
    async fn call(&self, method: &str, params: Value) -> Result<Value, ToolError> {
        match method {
            "greet" => Ok(json!({
                "message": self.0.greet(params.get("name").and_then(Value::as_str).unwrap_or("world"))
            })),
            _ => Err(ToolError::method_not_found(method)),
        }
    }
}

const SPEC: &str = r#"{
  "opentool": "1.1.0",
  "info": { "title": "Vitul Example", "version": "0.1.0" },
  "functions": [{
    "name": "greet",
    "description": "Return a greeting.",
    "parameters": [{ "name": "name", "schema": { "type": "string" }, "required": true }],
    "return": { "name": "result", "schema": { "type": "object", "properties": { "message": { "type": "string" } } } }
  }]
}"#;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
    let business = Arc::new(ExampleBusiness);
    let server = OpenToolServer::builder(ExampleTool(business))
        .version("0.1.0")
        .spec_json(SPEC)
        .max_request_body_bytes(1024 * 1024)
        .build();
    let listener = tokio::net::TcpListener::bind(("127.0.0.1", 0)).await?;
    let port = listener.local_addr()?.port();
    let keys = callback::SessionKey::default();
    let router = callback::protect(server.router(), keys.clone());
    let registration = tokio::spawn(appkit::run(port, keys));
    axum::serve(listener, router)
        .with_graceful_shutdown(async {
            let _ = tokio::signal::ctrl_c().await;
        })
        .await?;
    registration.abort();
    server.stop().await?;
    Ok(())
}
