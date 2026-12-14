use std::env;
use std::path::PathBuf;

fn main() {
    println!("cargo:rerun-if-changed=src/lib.rs");

    let out_dir = PathBuf::from(env::var("OUT_DIR").expect("OUT_DIR must be set by Cargo"));
    let generated_cs = out_dir.join("NativeMethods.g.cs");

    csbindgen::Builder::default()
        .input_extern_file("src/lib.rs")
        .csharp_dll_name("oneboard_ffi")
        .csharp_namespace("OneBoard.NativeBridge.Interop")
        .csharp_class_name("NativeMethods")
        .generate_csharp_file(&generated_cs)
        .expect("csbindgen failed to generate C# P/Invoke bindings");
}
