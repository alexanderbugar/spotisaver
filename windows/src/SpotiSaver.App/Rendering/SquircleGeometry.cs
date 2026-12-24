using System.Numerics;
using Microsoft.Graphics.Canvas.Geometry;
using Microsoft.UI.Composition;

namespace SpotiSaver.App.Rendering;

/// <summary>
/// Builds true Apple-style G2-continuous squircle geometry (matching CALayer.cornerCurve = .continuous)
/// as a WinUI 3 CompositionPath for both CompositionGeometricClip and ShapeVisual edge highlights.
/// </summary>
public static class SquircleGeometry
{
    // Exact continuous-corner Bezier factors (matched to Apple continuous rounded rectangles).
    private const float EdgeExtent = 1.528665f;
    private const float C1A = 1.088493f;
    private const float C2A = 0.868407f;
    private const float P1X = 0.631494f;
    private const float P1Y = 0.074911f;
    private const float C1B = 0.372824f;
    private const float C2B = 0.169060f;

    public static CompositionPath CreatePath(float width, float height, float cornerRadius)
    {
        float halfMin = MathF.Min(width, height) * 0.5f;
        float r = Math.Clamp(cornerRadius, 0f, halfMin);

        using var builder = new CanvasPathBuilder(null);

        if (r < 0.5f)
        {
            builder.BeginFigure(0f, 0f);
            builder.AddLine(width, 0f);
            builder.AddLine(width, height);
            builder.AddLine(0f, height);
            builder.EndFigure(CanvasFigureLoop.Closed);
        }
        else
        {
            // Clamp corner extent to half the shortest side so opposite corners never cross.
            float p = MathF.Min(halfMin, r * EdgeExtent);
            float s = p / EdgeExtent;

            // Start on top edge after top-left corner, trace clockwise.
            builder.BeginFigure(p, 0f);

            // Top edge -> Top-right corner
            builder.AddLine(width - p, 0f);
            builder.AddCubicBezier(
                new Vector2(width - C1A * s, 0f),
                new Vector2(width - C2A * s, 0f),
                new Vector2(width - P1X * s, P1Y * s));
            builder.AddCubicBezier(
                new Vector2(width - C1B * s, C2B * s),
                new Vector2(width - C2B * s, C1B * s),
                new Vector2(width - P1Y * s, P1X * s));
            builder.AddCubicBezier(
                new Vector2(width, C2A * s),
                new Vector2(width, C1A * s),
                new Vector2(width, p));

            // Right edge -> Bottom-right corner
            builder.AddLine(width, height - p);
            builder.AddCubicBezier(
                new Vector2(width, height - C1A * s),
                new Vector2(width, height - C2A * s),
                new Vector2(width - P1Y * s, height - P1X * s));
            builder.AddCubicBezier(
                new Vector2(width - C2B * s, height - C1B * s),
                new Vector2(width - C1B * s, height - C2B * s),
                new Vector2(width - P1X * s, height - P1Y * s));
            builder.AddCubicBezier(
                new Vector2(width - C2A * s, height),
                new Vector2(width - C1A * s, height),
                new Vector2(width - p, height));

            // Bottom edge -> Bottom-left corner
            builder.AddLine(p, height);
            builder.AddCubicBezier(
                new Vector2(C1A * s, height),
                new Vector2(C2A * s, height),
                new Vector2(P1X * s, height - P1Y * s));
            builder.AddCubicBezier(
                new Vector2(C1B * s, height - C2B * s),
                new Vector2(C2B * s, height - C1B * s),
                new Vector2(P1Y * s, height - P1X * s));
            builder.AddCubicBezier(
                new Vector2(0f, height - C2A * s),
                new Vector2(0f, height - C1A * s),
                new Vector2(0f, height - p));

            // Left edge -> Top-left corner
            builder.AddLine(0f, p);
            builder.AddCubicBezier(
                new Vector2(0f, C1A * s),
                new Vector2(0f, C2A * s),
                new Vector2(P1Y * s, P1X * s));
            builder.AddCubicBezier(
                new Vector2(C2B * s, C1B * s),
                new Vector2(C1B * s, C2B * s),
                new Vector2(P1X * s, P1Y * s));
            builder.AddCubicBezier(
                new Vector2(C2A * s, 0f),
                new Vector2(C1A * s, 0f),
                new Vector2(p, 0f));

            builder.EndFigure(CanvasFigureLoop.Closed);
        }

        using var geometry = CanvasGeometry.CreatePath(builder);
        return new CompositionPath(geometry);
    }
}
