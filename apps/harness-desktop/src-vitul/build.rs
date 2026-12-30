use std::{env, fs, path::PathBuf};

fn main() {
    let manifest_dir = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").unwrap());
    let vitul_config = manifest_dir.join("vitul.conf.json");
    let tauri_config = manifest_dir.join("tauri.conf.json");

    println!("cargo:rerun-if-changed={}", vitul_config.display());
    fs::copy(&vitul_config, &tauri_config)
        .expect("failed to project Vitul configuration for tauri-build");

    tauri_build::build()
}
