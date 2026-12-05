use std::env;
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

fn build_macos() {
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
        "Carbon",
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

fn build_windows() {
    println!("cargo:rerun-if-changed=native/voxscreen_bridge.h");
    println!("cargo:rerun-if-changed=native/win/voxscreen_win_internal.h");
    println!("cargo:rerun-if-changed=native/win/capture_engine_win.cpp");
    println!("cargo:rerun-if-changed=native/win/transcriber_win.cpp");
    println!("cargo:rerun-if-changed=native/win/app_ui_win.cpp");

    let mut build = cc::Build::new();
    build
        .cpp(true)
        .file("native/win/capture_engine_win.cpp")
        .file("native/win/transcriber_win.cpp")
        .file("native/win/app_ui_win.cpp")
        .include("native")
        .include("native/win")
        .define("UNICODE", None)
        .define("_UNICODE", None)
        .define("WIN32_LEAN_AND_MEAN", None)
        .define("NOMINMAX", None);

    if env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("msvc") {
        build
            .flag("/std:c++17")
            .flag("/EHsc")
            .flag("/W3")
            .flag("/utf-8");
    } else {
        build
            .flag("-std=c++17")
            .flag("-Wall")
            .flag("-Wextra")
            .flag("-Wno-unused-parameter");
    }

    build.compile("voxscreen_native");

    for lib in [
        "user32",
        "gdi32",
        "shell32",
        "ole32",
        "oleaut32",
        "uuid",
        "comctl32",
        "dwmapi",
        "d3d11",
        "dxgi",
        "mf",
        "mfplat",
        "mfreadwrite",
        "mfuuid",
        "avrt",
        "mmdevapi",
        "propsys",
        "shlwapi",
        "sapi",
    ] {
        println!("cargo:rustc-link-lib={lib}");
    }
}

fn main() {
    let target_os = env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    match target_os.as_str() {
        "macos" => build_macos(),
        "windows" => build_windows(),
        other => panic!("Unsupported target OS for VoxScreen: {other}. Supported: macos, windows."),
    }
}
