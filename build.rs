use std::path::Path;
use std::process::Command;

fn detect_macos_sdk() -> Option<String> {
    if let Ok(out) = Command::new("xcrun").args(["--show-sdk-path"]).output() {
        if out.status.success() {
            let sdk = String::from_utf8_lossy(&out.stdout).trim().to_string();
            if !sdk.is_empty() && Path::new(&sdk).exists() {
                return Some(sdk);
            }
        }
    }

    let clt_sdk = "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk";
    if Path::new(clt_sdk).exists() {
        return Some(clt_sdk.to_string());
    }

    None
}

fn main() {
    println!("cargo:rerun-if-changed=native/voxscreen_bridge.h");
    println!("cargo:rerun-if-changed=native/voxscreen_internal.h");
    println!("cargo:rerun-if-changed=native/capture_engine.m");
    println!("cargo:rerun-if-changed=native/transcriber.m");
    println!("cargo:rerun-if-changed=native/app_ui.m");

    let mut build = cc::Build::new();
    build
        .file("native/capture_engine.m")
        .file("native/transcriber.m")
        .file("native/app_ui.m")
        .include("native")
        .flag("-fobjc-arc")
        .flag("-mmacosx-version-min=15.0")
        .flag("-Wall")
        .flag("-Wextra")
        .flag("-Wno-unused-parameter");

    if let Some(sdk) = detect_macos_sdk() {
        build.flag("-isysroot");
        build.flag(&sdk);
    }

    build.compile("voxscreen_native");

    for framework in [
        "AppKit",
        "Foundation",
        "ScreenCaptureKit",
        "AVFoundation",
        "CoreMedia",
        "CoreVideo",
        "CoreGraphics",
        "CoreAudio",
        "AudioToolbox",
        "QuartzCore",
        "Speech",
    ] {
        println!("cargo:rustc-link-lib=framework={framework}");
    }
}
