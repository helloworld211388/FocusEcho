fn main() {
    println!("cargo:rerun-if-changed=FocusEcho.ico");
    winresource::WindowsResource::new()
        .set_icon("FocusEcho.ico")
        .set("FileDescription", "FocusEcho")
        .set("ProductName", "FocusEcho")
        .compile()
        .expect("Windows SDK resource compiler");
}
