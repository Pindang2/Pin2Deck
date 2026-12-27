#[cfg(windows)]
fn main() {
    use std::{env, path::PathBuf, process::Command};

    println!("cargo:rerun-if-changed=assets/version.rc");
    if env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") {
        return;
    }
    let sdk = find_msvc_tools::find_windows_sdk(env::consts::ARCH)
        .expect("Windows SDK required to embed the host version");
    let rc = sdk
        .path()
        .map(|dir| dir.join("rc.exe"))
        .find(|p| p.is_file())
        .expect("Windows SDK resource compiler not found");
    let output = PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("version.res");
    let status = Command::new(rc)
        .args([
            "/nologo",
            "/d",
            concat!("MAJOR=", env!("CARGO_PKG_VERSION_MAJOR")),
            "/d",
            concat!("MINOR=", env!("CARGO_PKG_VERSION_MINOR")),
            "/d",
            concat!("PATCH=", env!("CARGO_PKG_VERSION_PATCH")),
            "/d",
            concat!("VERSION_TEXT=\"", env!("CARGO_PKG_VERSION"), "\""),
            "/fo",
        ])
        .arg(&output)
        .arg("assets/version.rc")
        .status()
        .expect("Could not run rc.exe");
    assert!(
        status.success(),
        "Could not compile the host version resource"
    );
    println!(
        "cargo:rustc-link-arg-bin=pin2deck-server={}",
        output.display()
    );
}

#[cfg(not(windows))]
fn main() {}
