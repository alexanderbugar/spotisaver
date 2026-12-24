using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using SpotiSaver.Core.Models;

namespace SpotiSaver.Core.Storage;

/// <summary>
/// Encrypts Spotify OAuth tokens at rest using Windows DPAPI (CurrentUser scope).
/// Works silently for headless Task Scheduler sync without ever blocking on an interactive UI dialog.
/// </summary>
public static class TokenStore
{
    private static readonly byte[] Entropy = Encoding.UTF8.GetBytes("local.bugar.spotisaver.spotify.v1");

    public static SpotifyTokens? Load()
    {
        try
        {
            if (!File.Exists(SpotiSaverStorage.TokensPath))
                return null;

            var protectedBytes = File.ReadAllBytes(SpotiSaverStorage.TokensPath);
            var plainBytes = ProtectedData.Unprotect(protectedBytes, Entropy, DataProtectionScope.CurrentUser);
            return JsonSerializer.Deserialize<SpotifyTokens>(plainBytes);
        }
        catch
        {
            return null;
        }
    }

    public static void Save(SpotifyTokens tokens)
    {
        SpotiSaverStorage.EnsureDirectoriesExist();
        var plainBytes = JsonSerializer.SerializeToUtf8Bytes(tokens);
        var protectedBytes = ProtectedData.Protect(plainBytes, Entropy, DataProtectionScope.CurrentUser);
        SpotiSaverStorage.WriteAtomic(SpotiSaverStorage.TokensPath, protectedBytes);
    }

    public static void Clear()
    {
        try
        {
            if (File.Exists(SpotiSaverStorage.TokensPath))
                File.Delete(SpotiSaverStorage.TokensPath);
        }
        catch
        {
            // Ignore cleanup failure.
        }
    }
}
