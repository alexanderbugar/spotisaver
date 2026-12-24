using Microsoft.UI.Xaml.Controls;

namespace SpotiSaver.App.Controls;

public sealed partial class SpotifyGlyph : UserControl
{
    public double GlyphSize
    {
        get => RootBox.Width;
        set
        {
            RootBox.Width = value;
            RootBox.Height = value;
        }
    }

    public SpotifyGlyph()
    {
        InitializeComponent();
    }
}
