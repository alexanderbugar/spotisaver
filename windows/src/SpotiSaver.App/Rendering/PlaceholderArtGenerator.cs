using System.IO;
using Microsoft.UI.Xaml.Media;
using Windows.Storage.Streams;

namespace SpotiSaver.App.Rendering;

/// <summary>
/// Generates the exact 16 studio-grade abstract covers shown before the user connects Spotify,
/// matching SpotiSaver macOS's palettes, luminous orb glow, and vinyl disc silhouette.
/// Encodes directly to an uncompressed 32-bit BMP stream for instant zero-dependency WIC loading.
/// </summary>
public static class PlaceholderArtGenerator
{
    private readonly record struct Rgb(float R, float G, float B);

    private static readonly (Rgb Top, Rgb Bottom, Rgb Orb)[] Palettes =
    [
        (new(0.94f, 0.30f, 0.38f), new(0.45f, 0.12f, 0.34f), new(0.99f, 0.72f, 0.45f)),
        (new(0.12f, 0.56f, 0.92f), new(0.08f, 0.19f, 0.46f), new(0.45f, 0.88f, 0.98f)),
        (new(0.15f, 0.72f, 0.44f), new(0.06f, 0.28f, 0.24f), new(0.62f, 0.96f, 0.68f)),
        (new(0.96f, 0.58f, 0.18f), new(0.52f, 0.16f, 0.14f), new(1.00f, 0.88f, 0.48f)),
        (new(0.58f, 0.32f, 0.94f), new(0.18f, 0.10f, 0.40f), new(0.94f, 0.54f, 0.86f)),
        (new(0.20f, 0.24f, 0.30f), new(0.08f, 0.09f, 0.12f), new(0.55f, 0.64f, 0.74f)),
        (new(0.86f, 0.24f, 0.56f), new(0.26f, 0.09f, 0.28f), new(0.98f, 0.66f, 0.78f)),
        (new(0.14f, 0.66f, 0.68f), new(0.06f, 0.24f, 0.32f), new(0.58f, 0.94f, 0.86f)),
        (new(0.82f, 0.64f, 0.32f), new(0.34f, 0.22f, 0.12f), new(0.98f, 0.90f, 0.64f)),
        (new(0.34f, 0.40f, 0.92f), new(0.12f, 0.12f, 0.36f), new(0.70f, 0.74f, 1.00f)),
        (new(0.90f, 0.38f, 0.24f), new(0.32f, 0.12f, 0.16f), new(0.98f, 0.76f, 0.56f)),
        (new(0.46f, 0.72f, 0.28f), new(0.14f, 0.28f, 0.16f), new(0.84f, 0.96f, 0.54f)),
        (new(0.22f, 0.50f, 0.72f), new(0.08f, 0.16f, 0.28f), new(0.76f, 0.88f, 0.96f)),
        (new(0.76f, 0.24f, 0.30f), new(0.22f, 0.07f, 0.11f), new(0.96f, 0.62f, 0.58f)),
        (new(0.38f, 0.26f, 0.58f), new(0.12f, 0.08f, 0.20f), new(0.82f, 0.72f, 0.98f)),
        (new(0.26f, 0.62f, 0.54f), new(0.09f, 0.20f, 0.22f), new(0.74f, 0.95f, 0.84f))
    ];

    public static int Count => Palettes.Length;

    public static List<LoadedImageSurface> CreatePlaceholderSurfaces(int size = 256)
    {
        var surfaces = new List<LoadedImageSurface>(Palettes.Length);
        for (var i = 0; i < Palettes.Length; i++)
        {
            var bmpBytes = RenderBmp(i, size);
            var stream = new InMemoryRandomAccessStream();
            using (var netStream = stream.AsStreamForWrite())
            {
                netStream.Write(bmpBytes, 0, bmpBytes.Length);
                netStream.Flush();
            }
            stream.Seek(0);
            surfaces.Add(LoadedImageSurface.StartLoadFromStream(stream));
        }
        return surfaces;
    }

    private static byte[] RenderBmp(int index, int size)
    {
        var (c0, c1, orb) = Palettes[index];
        var pixelBytes = size * size * 4;
        var buffer = new byte[54 + pixelBytes];

        // 14-byte BITMAPFILEHEADER
        buffer[0] = (byte)'B';
        buffer[1] = (byte)'M';
        WriteInt32(buffer, 2, buffer.Length);
        WriteInt32(buffer, 10, 54);

        // 40-byte BITMAPINFOHEADER (negative height = top-down BGRA)
        WriteInt32(buffer, 14, 40);
        WriteInt32(buffer, 18, size);
        WriteInt32(buffer, 22, -size);
        WriteInt16(buffer, 26, 1);
        WriteInt16(buffer, 28, 32);
        WriteInt32(buffer, 34, pixelBytes);

        float invSize = 1f / size;
        float orbCx = size * (0.28f + 0.44f * ((index * 37) % 10) / 10f);
        float orbCy = size * (0.30f + 0.42f * ((index * 53) % 10) / 10f);
        float orbRadius = size * 0.58f;
        float invOrbRadius = 1f / orbRadius;

        float mid = size * 0.5f;
        float ringRadius = size * 0.24f;
        float ringStrokeHalf = MathF.Max(1.0f, size * 0.005f);
        bool even = index % 2 == 0;

        int offset = 54;
        for (int y = 0; y < size; y++)
        {
            float ny = y * invSize;
            float dyMid = y - mid;
            float dyOrb = y - orbCy;

            for (int x = 0; x < size; x++)
            {
                float nx = x * invSize;

                // Diagonal linear gradient
                float t = even ? (nx + (1f - ny)) * 0.5f : ((1f - nx) + (1f - ny)) * 0.5f;
                float r = c0.R + (c1.R - c0.R) * t;
                float g = c0.G + (c1.G - c0.G) * t;
                float b = c0.B + (c1.B - c0.B) * t;

                // Soft luminous radial orb
                float dxOrb = x - orbCx;
                float distOrb = MathF.Sqrt(dxOrb * dxOrb + dyOrb * dyOrb) * invOrbRadius;
                if (distOrb < 1f)
                {
                    float oa = 0.65f * (1f - distOrb);
                    r = r * (1f - oa) + orb.R * oa;
                    g = g * (1f - oa) + orb.G * oa;
                    b = b * (1f - oa) + orb.B * oa;
                }

                // Subtle vinyl disc silhouette & crisp ring
                float dxMid = x - mid;
                float distMid = MathF.Sqrt(dxMid * dxMid + dyMid * dyMid);
                if (distMid < ringRadius)
                {
                    const float discAlpha = 0.14f;
                    r *= 1f - discAlpha;
                    g *= 1f - discAlpha;
                    b *= 1f - discAlpha;
                }

                float ringDelta = MathF.Abs(distMid - ringRadius);
                if (ringDelta < ringStrokeHalf + 0.75f)
                {
                    float edge = Math.Clamp(1f - MathF.Max(0f, ringDelta - ringStrokeHalf) / 0.75f, 0f, 1f);
                    float sa = 0.18f * edge;
                    r = r * (1f - sa) + sa;
                    g = g * (1f - sa) + sa;
                    b = b * (1f - sa) + sa;
                }

                buffer[offset++] = ToByte(b);
                buffer[offset++] = ToByte(g);
                buffer[offset++] = ToByte(r);
                buffer[offset++] = 255;
            }
        }

        return buffer;
    }

    private static byte ToByte(float v) => (byte)Math.Clamp((int)(v * 255f + 0.5f), 0, 255);

    private static void WriteInt16(byte[] buf, int offset, short value)
    {
        buf[offset] = (byte)(value & 0xFF);
        buf[offset + 1] = (byte)((value >> 8) & 0xFF);
    }

    private static void WriteInt32(byte[] buf, int offset, int value)
    {
        buf[offset] = (byte)(value & 0xFF);
        buf[offset + 1] = (byte)((value >> 8) & 0xFF);
        buf[offset + 2] = (byte)((value >> 16) & 0xFF);
        buf[offset + 3] = (byte)((value >> 24) & 0xFF);
    }
}
