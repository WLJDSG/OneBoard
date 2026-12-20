//! Exercise the native ABI with synthetic codes. The memory-hard host login
//! deliberately rejects concurrent work, so serialize tests using that resource.
#![cfg(not(target_arch = "wasm32"))]

use oneboard_remote::*;
use std::sync::Mutex;

static SERIAL: Mutex<()> = Mutex::new(());
const CODE: &[u8] = b"001234";

fn client(code: &[u8]) -> (u64, Vec<u8>) {
    let mut request = vec![0; 1024];
    let mut len = u32::MAX;
    let handle = unsafe {
        ob_remote_pake_client_start_v1(
            code.as_ptr(),
            code.len() as u32,
            request.as_mut_ptr(),
            1024,
            &mut len,
        )
    };
    assert!(len <= 1024);
    assert_eq!(handle == 0, len == 0);
    request.truncate(len as usize);
    (handle, request)
}

fn server(request: &[u8]) -> (u64, Vec<u8>) {
    let mut response = vec![0; 1024];
    let mut len = u32::MAX;
    let handle = unsafe {
        ob_remote_pake_server_start_v1(
            CODE.as_ptr(),
            6,
            request.as_ptr(),
            request.len() as u32,
            response.as_mut_ptr(),
            1024,
            &mut len,
        )
    };
    assert!(len <= 1024);
    assert_eq!(handle == 0, len == 0);
    response.truncate(len as usize);
    (handle, response)
}

fn start(code: &[u8]) -> (u64, u64, Vec<u8>) {
    let (client, request) = client(code);
    let (host, response) = server(&request);
    assert_ne!(client, 0);
    assert_ne!(host, 0);
    assert_ne!(client, host);
    (client, host, response)
}

fn finish_client(handle: u64, response: &[u8]) -> (Vec<u8>, [u8; 32]) {
    let mut final_message = vec![0; 1024];
    let mut key = [255; 32];
    let len = unsafe {
        ob_remote_pake_client_finish_v1(
            handle,
            response.as_ptr(),
            response.len() as u32,
            final_message.as_mut_ptr(),
            1024,
            key.as_mut_ptr(),
            32,
        )
    };
    assert!(len <= 1024);
    assert_eq!(len == 0, key == [0; 32]);
    final_message.truncate(len as usize);
    (final_message, key)
}

fn finish_server(handle: u64, final_message: &[u8]) -> Option<[u8; 32]> {
    let mut key = [255; 32];
    let ok = unsafe {
        ob_remote_pake_server_finish_v1(
            handle,
            final_message.as_ptr(),
            final_message.len() as u32,
            key.as_mut_ptr(),
            32,
        )
    };
    assert!(ok <= 1);
    assert_eq!(ok == 0, key == [0; 32]);
    (ok == 1).then_some(key)
}

#[test]
fn leading_zero_code_produces_the_same_single_use_key_on_both_sides() {
    let _guard = SERIAL.lock().unwrap();
    let (client, host, response) = start(CODE);
    let (proof, key) = finish_client(client, &response);
    assert!(!proof.is_empty());
    assert!(finish_server(host, &proof) == Some(key));
    assert!(finish_client(client, &response).0.is_empty());
    assert!(finish_server(host, &proof).is_none());
}

#[test]
fn wrong_code_and_invalid_proof_produce_no_key() {
    let _guard = SERIAL.lock().unwrap();
    let (client, host, response) = start(b"901234");
    assert!(finish_client(client, &response).0.is_empty());
    ob_remote_pake_destroy_v1(host);

    let (client, host, response) = start(CODE);
    let (mut proof, _) = finish_client(client, &response);
    assert!(!proof.is_empty());
    proof[0] ^= 1;
    assert!(finish_server(host, &proof).is_none());
    proof[0] ^= 1;
    assert!(finish_server(host, &proof).is_none());
}

#[test]
fn reject_invalid_digits_sizes_null_pointers_and_cancelled_handles() {
    let _guard = SERIAL.lock().unwrap();
    for code in [&b"12345"[..], b"1234567", b"12345x", b"12345\0"] {
        assert_eq!(client(code).0, 0);
    }
    let mut out = [0; 1024];
    let mut len = u32::MAX;
    unsafe {
        assert_eq!(
            ob_remote_pake_client_start_v1(std::ptr::null(), 6, out.as_mut_ptr(), 1024, &mut len,),
            0
        );
        assert_eq!(len, 0);
        assert_eq!(
            ob_remote_pake_client_start_v1(CODE.as_ptr(), 6, out.as_mut_ptr(), 1, &mut len,),
            0
        );
        assert_eq!(
            ob_remote_pake_client_start_v1(
                CODE.as_ptr(),
                6,
                out.as_mut_ptr(),
                1024,
                std::ptr::null_mut(),
            ),
            0
        );
    }
    let (handle, mut request) = client(CODE);
    assert_ne!(handle, 0);
    assert_eq!(server(&request[1..]).0, 0);
    request.push(0);
    assert_eq!(server(&request).0, 0);
    assert_eq!(server(&[0; 1025]).0, 0);
    ob_remote_pake_destroy_v1(handle);
    ob_remote_pake_destroy_v1(handle);
    assert!(finish_client(handle, &[0; 1025]).0.is_empty());
}

#[test]
fn trailing_bytes_wrong_role_and_short_key_buffer_consume_the_handle() {
    let _guard = SERIAL.lock().unwrap();
    let (handle, host, mut response) = start(CODE);
    response.push(0);
    assert!(finish_client(handle, &response).0.is_empty());
    response.pop();
    assert!(finish_client(handle, &response).0.is_empty());
    assert!(finish_client(host, &response).0.is_empty());
    assert!(finish_server(host, &[]).is_none());

    let (handle, host, response) = start(CODE);
    let (mut proof, _) = finish_client(handle, &response);
    assert!(!proof.is_empty());
    proof.push(0);
    assert!(finish_server(host, &proof).is_none());
    proof.pop();
    assert!(finish_server(host, &proof).is_none());

    let (handle, host, response) = start(CODE);
    let mut out = [0; 1024];
    let mut short_key = [7; 31];
    assert_eq!(
        unsafe {
            ob_remote_pake_client_finish_v1(
                handle,
                response.as_ptr(),
                response.len() as u32,
                out.as_mut_ptr(),
                1024,
                short_key.as_mut_ptr(),
                31,
            )
        },
        0
    );
    assert_eq!(short_key, [7; 31]);
    assert!(finish_client(handle, &response).0.is_empty());
    ob_remote_pake_destroy_v1(host);
}
