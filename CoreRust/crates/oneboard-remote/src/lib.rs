//! Remote-desktop decisions, independent of the UI, RTC implementation and network.
//! Only the budget ABI is linked into the Worker.

#![forbid(unsafe_op_in_unsafe_fn)]

mod budget;
pub use budget::ob_remote_budget_v1;

#[cfg(not(target_arch = "wasm32"))]
mod pairing;
#[cfg(not(target_arch = "wasm32"))]
pub use pairing::{
    ob_remote_pake_client_finish_v1, ob_remote_pake_client_start_v1, ob_remote_pake_destroy_v1,
    ob_remote_pake_server_finish_v1, ob_remote_pake_server_start_v1,
};

#[cfg(not(target_arch = "wasm32"))]
mod protocol;
#[cfg(not(target_arch = "wasm32"))]
mod routing;
#[cfg(not(target_arch = "wasm32"))]
mod session;
#[cfg(not(target_arch = "wasm32"))]
pub use protocol::{ob_remote_file_region_v1, ob_remote_file_writable_v1};
#[cfg(not(target_arch = "wasm32"))]
pub use routing::{ob_remote_axis_v1, ob_remote_route_v1};
#[cfg(not(target_arch = "wasm32"))]
pub use session::{
    ob_remote_access_v1, ob_remote_begin_ice_v1, ob_remote_create, ob_remote_destroy,
    ob_remote_event, ob_remote_invitation_v1, ob_remote_signal_v1,
};

#[no_mangle]
pub extern "C" fn ob_remote_abi_version() -> u32 {
    1
}
