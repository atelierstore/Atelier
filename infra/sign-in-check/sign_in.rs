//! One password sign-in through Atelier's own Apple ID call, for the
//! sign-in check (#66): `atelier_appleid_sign_in` from
//! Packages/IDeviceBridge/src/appleid.rs, built into idevice-ffi with
//! isideload as build-rust.sh patches it, so Apple gets what Atelier
//! sends. The workflow builds it as one of idevice-ffi's examples, and
//! check.py runs it once for each try with a made-up address.
//!
//! ```text
//! sign_in <anisette server> <storage folder> <address> <password> [<client info> <user agent>]
//! ```
//!
//! It prints one line, `<code>\t<sub code>\t<message>`: the error the app
//! would get (`ATELIER_APPLEID_*`, and Apple's code or HTTP status), or
//! `0\t0\tsigned in`. The message is the error's chain of contexts, which
//! leaves out Apple's whole answer.

use std::ffi::{CStr, CString, c_char, c_void};
use std::process::ExitCode;
use std::ptr::null_mut;

use idevice_ffi::atelier_appleid::{
    AtelierAppleIdSession, atelier_appleid_session_free, atelier_appleid_sign_in,
    atelier_appleid_string_free,
};
use idevice_ffi::idevice_error_free;

/// Apple asking for a code would mean the made-up address signed in, so
/// the sign-in is cancelled there.
unsafe extern "C" fn no_code(
    _context: *mut c_void,
    _request: *const c_char,
    _response: *mut c_char,
    _capacity: libc::size_t,
) -> bool {
    false
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.len() != 4 && args.len() != 6 {
        eprintln!(
            "usage: sign_in <anisette server> <storage folder> <address> <password> [<client info> <user agent>]"
        );
        return ExitCode::from(2);
    }
    let Ok(args) = args
        .iter()
        .map(|arg| CString::new(arg.as_str()))
        .collect::<Result<Vec<_>, _>>()
    else {
        eprintln!("An argument has a NUL in it");
        return ExitCode::from(2);
    };
    let (client_info, user_agent) = match args.get(4..6) {
        Some([client_info, user_agent]) => (client_info.as_ptr(), user_agent.as_ptr()),
        _ => (std::ptr::null(), std::ptr::null()),
    };

    let mut session: *mut AtelierAppleIdSession = null_mut();
    let mut info: *mut c_char = null_mut();
    let error = unsafe {
        atelier_appleid_sign_in(
            args[2].as_ptr(),
            args[3].as_ptr(),
            args[0].as_ptr(),
            client_info,
            user_agent,
            args[1].as_ptr(),
            Some(no_code),
            null_mut(),
            &mut session,
            &mut info,
        )
    };
    if error.is_null() {
        unsafe {
            atelier_appleid_session_free(session);
            atelier_appleid_string_free(info);
        }
        println!("0\t0\tsigned in");
        return ExitCode::SUCCESS;
    }
    let (code, sub_code, message) = unsafe {
        let message = if (*error).message.is_null() {
            String::new()
        } else {
            CStr::from_ptr((*error).message).to_string_lossy().into_owned()
        };
        ((*error).code, (*error).sub_code, message)
    };
    unsafe { idevice_error_free(error) };
    let message: String = message
        .chars()
        .map(|c| if c.is_control() { ' ' } else { c })
        .collect();
    println!("{code}\t{sub_code}\t{message}");
    ExitCode::SUCCESS
}
