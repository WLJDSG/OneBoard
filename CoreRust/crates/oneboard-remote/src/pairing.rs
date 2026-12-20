//! Native-only, ephemeral OPAQUE login. Registration never leaves the host.
//! This authenticates a short code, not a device or a control permission.

use argon2::Argon2;
use hkdf::Hkdf;
use opaque_ke::generic_array::typenum::Unsigned;
use opaque_ke::{
    CipherSuite, ClientLogin, ClientLoginFinishParameters, ClientRegistration,
    CredentialFinalization, CredentialFinalizationLen, CredentialRequest, CredentialRequestLen,
    CredentialResponse, CredentialResponseLen, Ristretto255, ServerLogin, ServerLoginParameters,
    ServerRegistration, ServerSetup, TripleDh,
};
use rand::rngs::OsRng;
use sha2::Sha512;
use std::sync::Mutex;
use std::time::{Duration, Instant, SystemTime};
use zeroize::{Zeroize, Zeroizing};

struct Suite;

impl CipherSuite for Suite {
    type OprfCs = Ristretto255;
    type KeyExchange = TripleDh<Ristretto255, Sha512>;
    type Ksf = Argon2<'static>;
}

const CONTEXT: &[u8] = b"OneBoard/remote/short-code/v1";
const KEY_INFO: &[u8] = b"OneBoard/remote/invitation/v1/AES-256-GCM";
const REQUEST: usize = CredentialRequestLen::<Suite>::USIZE;
const RESPONSE: usize = CredentialResponseLen::<Suite>::USIZE;
const FINAL: usize = CredentialFinalizationLen::<Suite>::USIZE;
const KEY: usize = 32;
const _: () = assert!(REQUEST <= 1024 && RESPONSE <= 1024 && FINAL <= 1024);
const MAX_HANDLES: usize = 8;
const TTL: Duration = Duration::from_secs(90);

type Code = Zeroizing<[u8; 6]>;

enum State {
    Client(ClientLogin<Suite>, Code),
    Server(ServerLogin<Suite>),
}

struct Pending {
    id: u64,
    started: Instant,
    wall: SystemTime,
    state: Box<State>,
}

impl Pending {
    fn live(&self) -> bool {
        // An Apple device can sleep without advancing its monotonic clock.
        self.started.elapsed() < TTL && self.wall.elapsed().is_ok_and(|elapsed| elapsed < TTL)
    }
}

struct Registry {
    last: u64,
    pending: Vec<Pending>,
}

impl Registry {
    const fn new() -> Self {
        Self {
            last: 0,
            pending: Vec::new(),
        }
    }

    fn available(&mut self) -> bool {
        self.pending.retain(Pending::live);
        self.pending.len() < MAX_HANDLES
    }

    fn insert(&mut self, state: State) -> Option<u64> {
        if !self.available() {
            return None;
        }
        self.last = self.last.checked_add(1)?;
        self.pending.push(Pending {
            id: self.last,
            started: Instant::now(),
            wall: SystemTime::now(),
            state: Box::new(state),
        });
        Some(self.last)
    }

    fn take(&mut self, id: u64) -> Option<Pending> {
        self.pending.retain(Pending::live);
        let index = self.pending.iter().position(|p| p.id == id)?;
        Some(self.pending.swap_remove(index))
    }
}

static STATES: Mutex<Registry> = Mutex::new(Registry::new());
// At most one memory-hard computation per process. Never hold STATES while
// running Argon2, so cancelling another connection can immediately drop its state.
static ARGON: Mutex<()> = Mutex::new(());

fn parameters() -> ServerLoginParameters<'static, 'static> {
    ServerLoginParameters {
        context: Some(CONTEXT),
        ..Default::default()
    }
}

fn respond(
    code: &[u8],
    request: CredentialRequest<Suite>,
) -> Option<opaque_ke::ServerLoginStartResult<Suite>> {
    let setup = ServerSetup::<Suite>::new(&mut OsRng);
    let local = ClientRegistration::<Suite>::start(&mut OsRng, code).ok()?;
    let registration = ServerRegistration::start(&setup, local.message, CONTEXT).ok()?;
    let mut upload = local
        .state
        .finish(&mut OsRng, code, registration.message, Default::default())
        .ok()?;
    upload.export_key[..].zeroize();
    let record = ServerRegistration::finish(upload.message);
    ServerLogin::start(
        &mut OsRng,
        &setup,
        Some(record),
        request,
        CONTEXT,
        parameters(),
    )
    .ok()
}

fn invitation_key(session: &mut [u8], key: &mut [u8]) -> Option<()> {
    let hkdf = Hkdf::<Sha512>::from_prk(session);
    session.zeroize();
    hkdf.ok()?.expand(KEY_INFO, key).ok()
}

// Only construct slices after checking the exact serialized length. Some
// library decoders can legitimately consume just a prefix of a larger record.
unsafe fn input<'a>(ptr: *const u8, len: u32, expected: usize) -> Option<&'a [u8]> {
    if ptr.is_null() || len as usize != expected {
        return None;
    }
    Some(unsafe { std::slice::from_raw_parts(ptr, expected) })
}

unsafe fn output<'a>(ptr: *mut u8, cap: u32, required: usize) -> Option<&'a mut [u8]> {
    if ptr.is_null() || (cap as usize) < required {
        return None;
    }
    let buffer = unsafe { std::slice::from_raw_parts_mut(ptr, required) };
    buffer.fill(0);
    Some(buffer)
}

unsafe fn digits(code: *const u8, len: u32) -> Option<Code> {
    let bytes = unsafe { input(code, len, 6) }?;
    if !bytes.iter().all(u8::is_ascii_digit) {
        return None;
    }
    let mut pin = Zeroizing::new([0; 6]);
    pin.copy_from_slice(bytes);
    Some(pin)
}

fn boundary<T: Default>(action: impl FnOnce() -> Option<T> + std::panic::UnwindSafe) -> T {
    std::panic::catch_unwind(action)
        .ok()
        .flatten()
        .unwrap_or_default()
}

/// # Safety
/// Provide valid, disjoint input and output buffers of the declared sizes and
/// a writable aligned out_len. No caller-owned pointers are retained.
#[no_mangle]
pub unsafe extern "C" fn ob_remote_pake_client_start_v1(
    code: *const u8,
    code_len: u32,
    out: *mut u8,
    cap: u32,
    out_len: *mut u32,
) -> u64 {
    boundary(|| {
        let len = unsafe { out_len.as_mut() }?;
        *len = 0;
        let code = unsafe { digits(code, code_len) }?;
        let request = unsafe { output(out, cap, REQUEST) }?;
        let start = ClientLogin::<Suite>::start(&mut OsRng, &code[..]).ok()?;
        let message = start.message.serialize();
        let id = STATES
            .lock()
            .ok()?
            .insert(State::Client(start.state, code))?;
        request.copy_from_slice(&message);
        *len = REQUEST as u32;
        Some(id)
    })
}

/// # Safety
/// Provide valid, disjoint buffers of the declared sizes and a writable
/// aligned out_len. Do not run on a UI thread.
#[no_mangle]
pub unsafe extern "C" fn ob_remote_pake_server_start_v1(
    code: *const u8,
    code_len: u32,
    request: *const u8,
    request_len: u32,
    out: *mut u8,
    cap: u32,
    out_len: *mut u32,
) -> u64 {
    boundary(|| {
        let len = unsafe { out_len.as_mut() }?;
        *len = 0;
        let code = unsafe { digits(code, code_len) }?;
        let request = unsafe { input(request, request_len, REQUEST) }?;
        let response = unsafe { output(out, cap, RESPONSE) }?;
        let request = CredentialRequest::<Suite>::deserialize(request).ok()?;
        let _work = ARGON.try_lock().ok()?;
        if !STATES.lock().ok()?.available() {
            return None;
        }
        let start = respond(&code[..], request)?;
        let message = start.message.serialize();
        let id = STATES.lock().ok()?.insert(State::Server(start.state))?;
        response.copy_from_slice(&message);
        *len = RESPONSE as u32;
        Some(id)
    })
}

/// # Safety
/// Provide valid, disjoint buffers of the declared sizes. Do not run on a UI
/// thread. Consume the returned key only when this function returns nonzero.
#[no_mangle]
pub unsafe extern "C" fn ob_remote_pake_client_finish_v1(
    handle: u64,
    response: *const u8,
    response_len: u32,
    out: *mut u8,
    cap: u32,
    key: *mut u8,
    key_cap: u32,
) -> u32 {
    boundary(|| {
        let pending = STATES.lock().ok()?.take(handle);
        let key = unsafe { output(key, key_cap, KEY) }?;
        let final_message = unsafe { output(out, cap, FINAL) }?;
        let pending = pending?;
        let response = unsafe { input(response, response_len, RESPONSE) }?;
        let response = CredentialResponse::<Suite>::deserialize(response).ok()?;
        let _work = ARGON.lock().ok()?;
        if !pending.live() {
            return None;
        }
        let State::Client(client, code) = *pending.state else {
            return None;
        };
        let params = ClientLoginFinishParameters::new(Some(CONTEXT), Default::default(), None);
        let mut result = client
            .finish(&mut OsRng, &code[..], response, params)
            .ok()?;
        result.export_key[..].zeroize();
        invitation_key(&mut result.session_key[..], key)?;
        final_message.copy_from_slice(&result.message.serialize());
        Some(FINAL as u32)
    })
}

/// # Safety
/// Provide valid, disjoint buffers of the declared sizes. Consume the returned
/// key only when this function returns 1.
#[no_mangle]
pub unsafe extern "C" fn ob_remote_pake_server_finish_v1(
    handle: u64,
    final_message: *const u8,
    final_len: u32,
    key: *mut u8,
    key_cap: u32,
) -> u32 {
    boundary(|| {
        let pending = STATES.lock().ok()?.take(handle);
        let key = unsafe { output(key, key_cap, KEY) }?;
        let pending = pending?;
        let State::Server(server) = *pending.state else {
            return None;
        };
        let received = unsafe { input(final_message, final_len, FINAL) }?;
        let proof = CredentialFinalization::<Suite>::deserialize(received).ok()?;
        let mut result = server.finish(proof, parameters()).ok()?;
        invitation_key(&mut result.session_key[..], key)?;
        Some(1)
    })
}

#[no_mangle]
pub extern "C" fn ob_remote_pake_destroy_v1(handle: u64) {
    if let Ok(mut states) = STATES.lock() {
        states.take(handle);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn client() -> State {
        let code = Zeroizing::new(*b"000017");
        let start = ClientLogin::<Suite>::start(&mut OsRng, &code[..]).unwrap();
        State::Client(start.state, code)
    }

    #[test]
    fn expiration_and_capacity_do_not_evict_a_live_login_or_recycle_ids() {
        let mut registry = Registry::new();
        for id in 1..=MAX_HANDLES {
            assert_eq!(registry.insert(client()), Some(id as u64));
        }
        assert!(registry.insert(client()).is_none());
        registry.pending[0].wall -= TTL;
        assert_eq!(registry.insert(client()), Some(MAX_HANDLES as u64 + 1));
        assert!(registry.take(1).is_none());
        assert!(registry.take(2).is_some());
        assert!(registry.take(2).is_none());
        registry.pending[0].wall += Duration::from_secs(60);
        let backwards = registry.pending[0].id;
        assert!(registry.take(backwards).is_none());
        registry.last = u64::MAX;
        assert!(registry.insert(client()).is_none());
    }
}
