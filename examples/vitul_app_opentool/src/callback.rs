//! Authenticate the loopback OpenTool listener for the active AppKit session.
use axum::{
    extract::{Request, State},
    http::{header::AUTHORIZATION, Method, StatusCode},
    middleware::{from_fn_with_state, Next},
    response::{IntoResponse, Response},
    Router,
};
use hmac::{Hmac, Mac};
use sha2::Sha256;
use std::sync::Arc;
use tokio::sync::RwLock;

pub type SessionKey = Arc<RwLock<Option<String>>>;

pub fn protect(router: Router, keys: SessionKey) -> Router {
    router.layer(from_fn_with_state(keys, authenticate))
}

async fn authenticate(State(keys): State<SessionKey>, req: Request, next: Next) -> Response {
    let Some(key) = keys.read().await.clone() else {
        return StatusCode::UNAUTHORIZED.into_response();
    };
    if req.method() == Method::HEAD && req.uri().path() == "/opentool/version" {
        let nonce = req
            .headers()
            .get("x-agentos-challenge")
            .and_then(|v| v.to_str().ok());
        let Some(nonce) =
            nonce.filter(|n| n.len() == 64 && n.bytes().all(|b| b.is_ascii_hexdigit()))
        else {
            return StatusCode::BAD_REQUEST.into_response();
        };
        let mut mac = Hmac::<Sha256>::new_from_slice(key.as_bytes()).expect("valid HMAC key");
        mac.update(nonce.as_bytes());
        let proof = format!("{:x}", mac.finalize().into_bytes());
        return (StatusCode::NO_CONTENT, [("x-agentos-proof", proof)]).into_response();
    }
    if req
        .headers()
        .get(AUTHORIZATION)
        .and_then(|h| h.to_str().ok())
        != Some(format!("Bearer {key}").as_str())
    {
        return StatusCode::UNAUTHORIZED.into_response();
    }
    next.run(req).await
}
