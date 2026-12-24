namespace SpotiSaver.App.ViewModels;

public sealed record SettingsSearchEntry(
    string PageTag,
    string PageTitle,
    string Title,
    string Detail,
    string Keywords)
{
    public override string ToString() => $"{Title} — {PageTitle}";
}

public static class SettingsCatalog
{
    public static readonly IReadOnlyList<SettingsSearchEntry> Entries =
    [
        new("overview", "Overview", "Install screen saver", "Install SpotiSaver.scr and set it as your active Windows 11 screen saver.", "install scr system32 register screensaver"),
        new("overview", "Overview", "Windows Screen Saver Settings", "Open classic Windows Screen Saver Settings (desk.cpl).", "desk.cpl control panel timeout wait"),
        new("overview", "Overview", "Full-screen preview", "Test motion and squircles across all connected displays.", "preview test fullscreen multimonitor"),
        new("overview", "Overview", "Sync album covers", "Fetch artwork for your active Spotify source and refresh cache.", "sync refresh fetch spotify covers"),

        new("appearance", "Appearance", "Tile shape", "Choose Apple Music-style continuous squircles or edge-to-edge covers.", "squircle square apple music edge to edge"),
        new("appearance", "Appearance", "Rows", "Number of album rows across the height of the display.", "grid rows size density count"),
        new("appearance", "Appearance", "Tile spacing", "Gap between rounded album squircles.", "gap margin padding spacing"),
        new("appearance", "Appearance", "Corner curvature", "Continuous squircle roundness for each cover.", "corner radius roundness squircle"),
        new("appearance", "Appearance", "Edge highlight", "Trace each squircle with a delicate translucent rim.", "border rim outline highlight"),
        new("appearance", "Appearance", "Canvas backdrop", "Solid dark backdrop behind rounded tiles.", "background black obsidian dark studio"),
        new("appearance", "Appearance", "Transition style", "Spring Flip, Spring Pop, or Crossfade tile motion.", "animation flip spring pop crossfade motion"),
        new("appearance", "Appearance", "Swap interval", "Seconds between tile transitions.", "delay speed timer interval seconds"),
        new("appearance", "Appearance", "Spring tempo", "Adjust how briskly tiles turn and settle.", "spring physics speed stiffness damping"),

        new("source", "Music Source", "Artwork source", "Top Songs, All-Time History, Saved Albums, Liked Songs, or Combined Mix.", "source top songs all time albums liked mix"),
        new("source", "Music Source", "Top Songs window", "Rolling Spotify listening period (4 weeks, 6 months, past year).", "4 weeks 6 months year short medium long term"),
        new("source", "Music Source", "Album limit", "Maximum unique covers to keep in the mosaic cache.", "limit cap count quota max"),
        new("source", "Music Source", "Background refresh", "Runs briefly via Windows Task Scheduler with 0 MB idle RAM.", "background refresh schedule auto sync daily weekly task scheduler"),

        new("history", "History Import", "Import history files", "Load Streaming_History_Audio_*.json files from Spotify Privacy Settings.", "json import stats.fm extended streaming history lifetime"),
        new("history", "History Import", "Group history by", "Rank all-time history by Top Albums or Top Songs.", "albums songs tracks grouping"),
        new("history", "History Import", "Rank history by", "Order all-time favorites by listening time or play count.", "listening time hours play count plays"),
        new("history", "History Import", "Ignore skips under", "Minimum playback duration counted as a listen during import.", "skip threshold seconds filter"),

        new("spotify", "Spotify", "Spotify Client ID", "Personal app Client ID from Spotify Developer Dashboard.", "client id api token oauth pkce dashboard"),
        new("spotify", "Spotify", "Redirect URI", "Loopback callback URI (127.0.0.1:43821/callback) for PKCE.", "redirect url callback 127.0.0.1 loopback"),
        new("spotify", "Spotify", "Spotify account", "Sign in with OAuth PKCE; tokens encrypted via Windows DPAPI.", "login sign in oauth account disconnect dpapi"),

        new("about", "About", "Artwork cache", "Remove locally cached cover images from AppData.", "cache storage clear reset disk"),
        new("about", "About", "Privacy & attribution", "Local-first storage and Spotify API usage details.", "privacy spotify logo attribution terms")
    ];

    public static List<SettingsSearchEntry> Search(string query)
    {
        var words = query.Split(' ', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (words.Length == 0) return [];

        return Entries
            .Where(e => words.All(w =>
                e.Title.Contains(w, StringComparison.OrdinalIgnoreCase) ||
                e.Detail.Contains(w, StringComparison.OrdinalIgnoreCase) ||
                e.Keywords.Contains(w, StringComparison.OrdinalIgnoreCase) ||
                e.PageTitle.Contains(w, StringComparison.OrdinalIgnoreCase)))
            .ToList();
    }
}
