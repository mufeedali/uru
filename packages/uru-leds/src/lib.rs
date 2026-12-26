//! Uru's LED service: one writer for a device's lighting, driven by device profiles.
//!
//! The device specifics (which LEDs make up which zone, which backlight to follow) live in
//! profile files; the core only knows zones, settings and backends.

pub mod backend;
pub mod backlight;
pub mod core;
pub mod effect;
pub mod profile;
pub mod settings;
pub mod uevent;

/// The D-Bus name, object path and interface the daemon serves on the system bus.
pub const BUS_NAME: &str = "dev.mufeed.Uru.Leds1";
pub const OBJECT_PATH: &str = "/dev/mufeed/Uru/Leds1";
pub const INTERFACE: &str = "dev.mufeed.Uru.Leds1";
/// The polkit action every change is checked against.
pub const POLKIT_ACTION: &str = "dev.mufeed.Uru.leds.configure";
