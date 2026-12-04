#![cfg_attr(
    all(target_os = "windows", not(debug_assertions)),
    windows_subsystem = "windows"
)]

mod audio;
mod bridge;
mod config;
mod controller;
mod state;
mod transcript;

fn main() {
    if std::env::args().any(|a| a == "--version" || a == "-V") {
        println!("VoxScreen {}", env!("CARGO_PKG_VERSION"));
        return;
    }

    controller::init();
    bridge::run_ui();
}
