using System.Runtime.InteropServices;

namespace OneBoard.NativeBridge.Interop;

/// <summary>
/// 与 `CoreRust/crates/oneboard-ffi` 导出的 C-ABI 1-to-1 对齐的 P/Invoke 声明。
/// 对应 `oneboard_ffi.dll`（Windows x64 / ARM64）。
/// </summary>
public static unsafe partial class NativeMethods
{
    private const string DllName = "oneboard_ffi";

    [DllImport(DllName, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    public static extern uint oneboard_ffi_abi_version();

    [DllImport(DllName, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    public static extern uint oneboard_ffi_plugin_api_version();

    [DllImport(DllName, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    public static extern int oneboard_ffi_validate_manifest_json(byte* jsonPtr, nuint jsonLen);

    [DllImport(DllName, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    public static extern ulong oneboard_ffi_hash_bytes(byte* dataPtr, nuint dataLen);

    [DllImport(DllName, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    public static extern int oneboard_ffi_format_json(
        byte* jsonPtr,
        nuint jsonLen,
        [MarshalAs(UnmanagedType.U1)] bool compact,
        byte** outPtr,
        nuint* outLen);

    [DllImport(DllName, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    public static extern int oneboard_ffi_redact_text(
        byte* textPtr,
        nuint textLen,
        uint maskFlags,
        byte** outPtr,
        nuint* outLen);

    [DllImport(DllName, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    public static extern int oneboard_ffi_to_markdown_table(
        byte* textPtr,
        nuint textLen,
        byte** outPtr,
        nuint* outLen);

    [DllImport(DllName, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    public static extern int oneboard_ffi_score_search(
        byte* queryPtr,
        nuint queryLen,
        byte* candidatePtr,
        nuint candidateLen);

    [DllImport(DllName, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    public static extern int oneboard_ffi_encrypt_obbackup(
        byte* plainPtr,
        nuint plainLen,
        byte* passPtr,
        nuint passLen,
        byte** outPtr,
        nuint* outLen);

    [DllImport(DllName, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    public static extern int oneboard_ffi_decrypt_obbackup(
        byte* cipherPtr,
        nuint cipherLen,
        byte* passPtr,
        nuint passLen,
        byte** outPtr,
        nuint* outLen);

    [DllImport(DllName, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    public static extern void oneboard_ffi_free_bytes(byte* ptr, nuint len);
}
