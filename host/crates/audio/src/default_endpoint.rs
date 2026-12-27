use std::ffi::c_void;

use windows::Win32::Media::Audio::{ERole, eConsole, eMultimedia};
use windows::Win32::System::Com::{CLSCTX_ALL, CoCreateInstance};
use windows::core::{GUID, HRESULT, HSTRING, IUnknown, IUnknown_Vtbl, Interface, PCWSTR, Result};

const POLICY_CONFIG_CLIENT: GUID = GUID::from_u128(0x870af99c_171d_4f9e_af0d_e63df40c2bc9);

#[repr(transparent)]
#[derive(Clone)]
struct PolicyConfig(IUnknown);

// Windows exposes the default endpoint query publicly. The corresponding setter
// is isolated here because this interface is not shipped in the public SDK.
unsafe impl Interface for PolicyConfig {
    type Vtable = PolicyVtable;
    const IID: GUID = GUID::from_u128(0xf8679f50_850a_41cf_9c72_430f290290c8);
}

#[repr(C)]
struct PolicyVtable {
    base: IUnknown_Vtbl,
    earlier_methods: [usize; 10],
    set_default_endpoint: unsafe extern "system" fn(*mut c_void, PCWSTR, ERole) -> HRESULT,
}

pub fn set_default(id: &str, previous_console: Option<&str>) -> Result<()> {
    let config: PolicyConfig =
        unsafe { CoCreateInstance(&POLICY_CONFIG_CLIENT, None, CLSCTX_ALL) }?;
    let set = |id: &str, role: ERole| {
        let id = HSTRING::from(id);
        unsafe {
            (config.vtable().set_default_endpoint)(config.as_raw(), PCWSTR(id.as_ptr()), role).ok()
        }
    };
    set(id, eConsole)?;
    if let Err(error) = set(id, eMultimedia) {
        if let Some(previous) = previous_console {
            let _ = set(previous, eConsole);
        }
        return Err(error);
    }
    Ok(())
}
