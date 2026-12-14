using System.Text;
using OneBoard.NativeBridge.Interop;

namespace OneBoard.NativeBridge;

/// <summary>
/// 安全的托管封装层：在拷贝 Rust 输出字节后通过 `try/finally` 立即调用 `oneboard_ffi_free_bytes` 释放非托管内存。
/// </summary>
public static unsafe class CoreRustClient
{
    public const uint RedactFlagAll = 0x0F;

    public static uint GetAbiVersion() => NativeMethods.oneboard_ffi_abi_version();

    public static uint GetPluginApiVersion() => NativeMethods.oneboard_ffi_plugin_api_version();

    public static int ValidateManifestJson(string json)
    {
        var bytes = Encoding.UTF8.GetBytes(json);
        fixed (byte* ptr = bytes)
        {
            return NativeMethods.oneboard_ffi_validate_manifest_json(ptr, (nuint)bytes.Length);
        }
    }

    public static ulong HashBytes(ReadOnlySpan<byte> data)
    {
        fixed (byte* ptr = data)
        {
            return NativeMethods.oneboard_ffi_hash_bytes(ptr, (nuint)data.Length);
        }
    }

    public static string FormatJson(string json, bool compact = false)
    {
        var input = Encoding.UTF8.GetBytes(json);
        byte* outPtr = null;
        nuint outLen = 0;

        fixed (byte* inPtr = input)
        {
            var code = NativeMethods.oneboard_ffi_format_json(inPtr, (nuint)input.Length, compact, &outPtr, &outLen);
            if (code != 0)
            {
                throw new InvalidOperationException($"CoreRust format_json failed with error code {code}");
            }
        }

        return CopyAndFreeUtf8(outPtr, outLen);
    }

    public static string RedactPrivacyTextJson(string text, uint maskFlags = RedactFlagAll)
    {
        var input = Encoding.UTF8.GetBytes(text);
        byte* outPtr = null;
        nuint outLen = 0;

        fixed (byte* inPtr = input)
        {
            var code = NativeMethods.oneboard_ffi_redact_text(inPtr, (nuint)input.Length, maskFlags, &outPtr, &outLen);
            if (code != 0)
            {
                throw new InvalidOperationException($"CoreRust redact_text failed with error code {code}");
            }
        }

        return CopyAndFreeUtf8(outPtr, outLen);
    }

    public static string ToMarkdownTable(string text)
    {
        var input = Encoding.UTF8.GetBytes(text);
        byte* outPtr = null;
        nuint outLen = 0;

        fixed (byte* inPtr = input)
        {
            var code = NativeMethods.oneboard_ffi_to_markdown_table(inPtr, (nuint)input.Length, &outPtr, &outLen);
            if (code != 0)
            {
                throw new InvalidOperationException($"CoreRust to_markdown_table failed with error code {code}");
            }
        }

        return CopyAndFreeUtf8(outPtr, outLen);
    }

    public static int ScoreSearch(string query, string candidate)
    {
        var q = Encoding.UTF8.GetBytes(query);
        var c = Encoding.UTF8.GetBytes(candidate);
        fixed (byte* qPtr = q)
        fixed (byte* cPtr = c)
        {
            return NativeMethods.oneboard_ffi_score_search(qPtr, (nuint)q.Length, cPtr, (nuint)c.Length);
        }
    }

    public static byte[] EncryptObbackup(ReadOnlySpan<byte> plaintext, string passphrase)
    {
        var pass = Encoding.UTF8.GetBytes(passphrase);
        byte* outPtr = null;
        nuint outLen = 0;

        fixed (byte* pPtr = plaintext)
        fixed (byte* kPtr = pass)
        {
            var code = NativeMethods.oneboard_ffi_encrypt_obbackup(
                pPtr, (nuint)plaintext.Length, kPtr, (nuint)pass.Length, &outPtr, &outLen);
            if (code != 0)
            {
                throw new InvalidOperationException($"CoreRust encrypt_obbackup failed with error code {code}");
            }
        }

        return CopyAndFreeBytes(outPtr, outLen);
    }

    public static byte[] DecryptObbackup(ReadOnlySpan<byte> ciphertext, string passphrase)
    {
        var pass = Encoding.UTF8.GetBytes(passphrase);
        byte* outPtr = null;
        nuint outLen = 0;

        fixed (byte* cPtr = ciphertext)
        fixed (byte* kPtr = pass)
        {
            var code = NativeMethods.oneboard_ffi_decrypt_obbackup(
                cPtr, (nuint)ciphertext.Length, kPtr, (nuint)pass.Length, &outPtr, &outLen);
            if (code != 0)
            {
                throw new InvalidOperationException($"CoreRust decrypt_obbackup failed with error code {code}");
            }
        }

        return CopyAndFreeBytes(outPtr, outLen);
    }

    private static string CopyAndFreeUtf8(byte* ptr, nuint len)
    {
        var bytes = CopyAndFreeBytes(ptr, len);
        return Encoding.UTF8.GetString(bytes);
    }

    private static byte[] CopyAndFreeBytes(byte* ptr, nuint len)
    {
        if (ptr is null)
        {
            return Array.Empty<byte>();
        }

        try
        {
            var result = new byte[checked((int)len)];
            if (len > 0)
            {
                new ReadOnlySpan<byte>(ptr, result.Length).CopyTo(result);
            }

            return result;
        }
        finally
        {
            NativeMethods.oneboard_ffi_free_bytes(ptr, len);
        }
    }
}
