#![cfg_attr(not(test), windows_subsystem = "windows")]
mod ai;
mod app;
mod apps;
mod archive;
mod desktop;
mod model;
mod panel;
mod reader;
#[cfg(test)]
mod tests;
mod usage;
fn main() {
    if let Err(error) = desktop::run() {
        panel::error(&error)
    }
}
