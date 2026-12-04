mod audio;
mod bridge;
mod config;
mod controller;
mod state;
#[allow(dead_code)]
mod transcript;

fn main() {
    if std::env::args().any(|a| a == "--version" || a == "-V") {
        println!("VoxScreen {}", env!("CARGO_PKG_VERSION"));
        return;
    }

    controller::init();
    bridge::run_ui();
}
