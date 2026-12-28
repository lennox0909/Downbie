fn main() {
    let target_os = std::env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();

    #[cfg(feature = "self-contained")]
    if target_os == "windows" {
        windows_reactor_setup::as_self_contained();
    } else {
        println!(
            "cargo:warning=Self-contained setup is skipped for non-Windows target {target_os}; use --no-default-features."
        );
    }

    #[cfg(not(feature = "self-contained"))]
    {
        let _ = target_os;
        println!(
            "cargo:warning=Building framework-dependent; a compatible Windows App Runtime is required at startup."
        );
    }
}
