//! Only the M1 transport uses this static adapter. The contract is shared with the signed host.
#[path = "../../CoreRust/crates/oneboard-ffi/src/automation.rs"]
mod automation;
use oneboard_contracts::automation::MAX_FRAME_BYTES;
use std::ffi::{c_char, CString};

/// # Safety
/// The Swift adapter passes a borrowed input and releases exactly one returned C string.
#[no_mangle]
pub unsafe extern "C" fn ob_fixture_call(input: *const u8, len: usize) -> *mut c_char {
    if input.is_null() || len > 2 * MAX_FRAME_BYTES {
        return std::ptr::null_mut();
    }
    let data = unsafe { std::slice::from_raw_parts(input, len) };
    CString::new(automation::run(data).to_string()).map_or(std::ptr::null_mut(), CString::into_raw)
}

/// # Safety
/// Only accepts a live allocation from ob_fixture_call.
#[no_mangle]
pub unsafe extern "C" fn ob_fixture_free(value: *mut c_char) {
    if !value.is_null() {
        drop(unsafe { CString::from_raw(value) });
    }
}
