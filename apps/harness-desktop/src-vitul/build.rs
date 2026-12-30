use std::{env, fs, path::PathBuf};

fn main() {
    let manifest_dir = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").unwrap());
    let vitul_config = manifest_dir.join("vitul.conf.json");
    let tauri_config = manifest_dir.join("tauri.conf.json");

    println!("cargo:rerun-if-changed={}", vitul_config.display());
    fs::copy(&vitul_config, &tauri_config)
        .expect("failed to project Vitul configuration for tauri-build");

    if env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("macos") {
        println!("cargo:rerun-if-changed=src/media_thumbnail.m");
        cc::Build::new()
            .file("src/media_thumbnail.m")
            .flag("-fobjc-arc")
            .compile("harness_thumbnail");
        for framework in ["AppKit", "AVFoundation", "CoreMedia", "ImageIO"] {
            println!("cargo:rustc-link-lib=framework={framework}");
        }
    }
    tauri_build::build()
}
