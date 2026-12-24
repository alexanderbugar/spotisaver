using System.Diagnostics;
using System.Numerics;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using SpotiSaver.Core.Models;
using SpotiSaver.Core.Physics;
using SpotiSaver.Core.Storage;
using Windows.Foundation;
using Windows.UI;
using Windows.UI.ViewManagement;

namespace SpotiSaver.App.Rendering;

/// <summary>
/// High-refresh, zero-idle-CPU WinUI 3 Microsoft.UI.Composition mosaic canvas shared between the
/// full-screen Windows 11 screensaver and the live preview in SpotiSaver Settings.
/// Uses exact analytic SpringResponse physics and Apple-style continuous squircles.
/// Intentionally omits macOS notch veil, clock veil, and shadows.
/// </summary>
public sealed class MosaicCanvas : Grid
{
    private sealed class TileNode
    {
        public required ContainerVisual ContainerVisual { get; init; }
        public required ContainerVisual CardVisual { get; init; }
        public required SpriteVisual ImageVisual { get; init; }
        public required CompositionSurfaceBrush ImageBrush { get; init; }
        public required SpriteVisual IncomingVisual { get; init; }
        public required CompositionSurfaceBrush IncomingBrush { get; init; }
        public required SpriteVisual ShadeVisual { get; init; }
        public required ShapeVisual RimVisual { get; init; }
        public required CompositionSpriteShape RimShape { get; init; }

        public int CurrentRecordIndex = -1;
        public TileTransition? ActiveTransition;
    }

    private sealed class TileTransition
    {
        public double StartSeconds;
        public int TargetRecordIndex;
        public required LoadedImageSurface TargetSurface;
        public TileMotionStyle Style;
        public float Direction; // +1 or -1 for flip direction variety
        public bool SwappedMidpoint;
    }

    private readonly UISettings _uiSettings = new();
    private readonly Random _rng = new();
    private readonly Dictionary<string, LoadedImageSurface> _surfaceCache = new(StringComparer.OrdinalIgnoreCase);
    private readonly LinkedList<string> _lruKeys = new();
    private const int MaxCachedSurfaces = 240;

    private Compositor? _compositor;
    private ContainerVisual? _rootVisual;
    private SpriteVisual? _backgroundVisual;
    private CompositionColorBrush? _backgroundBrush;
    private ContainerVisual? _gridRootVisual;
    private CompositionColorBrush? _shadeBrush;
    private CompositionColorBrush? _rimBrush;

    private readonly List<TileNode> _tiles = [];
    private List<LoadedImageSurface> _placeholderSurfaces = [];

    private SpotiSaverConfig _config = new();
    private ArtworkManifest _manifest = new();
    private int _gridColumns;
    private int _gridRows;
    private float _currentTileSize;
    private int _lastSwappedTileIndex = -1;

    private bool _isAnimatingGrid;
    private bool _renderingHooked;
    private DispatcherTimer? _swapTimer;

    public bool IsPreviewSurface { get; set; }

    public MosaicCanvas()
    {
        Loaded += OnLoaded;
        Unloaded += OnUnloaded;
        SizeChanged += OnSizeChanged;
    }

    private void OnLoaded(object sender, RoutedEventArgs e)
    {
        EnsureCompositionInitialized();
        RebuildGrid();
        if (_isAnimatingGrid)
            RescheduleSwapTimer();
    }

    private void OnUnloaded(object sender, RoutedEventArgs e)
    {
        StopMotion();
        DisposeSurfaces();
    }

    private void OnSizeChanged(object sender, SizeChangedEventArgs e)
    {
        if (e.NewSize.Width <= 8 || e.NewSize.Height <= 8)
            return;

        EnsureCompositionInitialized();
        UpdateRootBounds((float)e.NewSize.Width, (float)e.NewSize.Height);
        RebuildGrid();
    }

    private void EnsureCompositionInitialized()
    {
        if (_compositor is not null)
            return;

        var hostVisual = ElementCompositionPreview.GetElementVisual(this);
        _compositor = hostVisual.Compositor;

        _rootVisual = _compositor.CreateContainerVisual();
        _rootVisual.Clip = _compositor.CreateInsetClip(0f, 0f, 0f, 0f);

        _backgroundBrush = _compositor.CreateColorBrush(ResolveBackgroundColor(_config.BackgroundStyle));
        _backgroundVisual = _compositor.CreateSpriteVisual();
        _backgroundVisual.Brush = _backgroundBrush;

        _gridRootVisual = _compositor.CreateContainerVisual();

        _shadeBrush = _compositor.CreateColorBrush(Colors.Black);
        _rimBrush = _compositor.CreateColorBrush(Color.FromArgb(28, 255, 255, 255));

        _rootVisual.Children.InsertAtBottom(_backgroundVisual);
        _rootVisual.Children.InsertAtTop(_gridRootVisual);

        ElementCompositionPreview.SetElementChildVisual(this, _rootVisual);

        if (_placeholderSurfaces.Count == 0)
            _placeholderSurfaces = PlaceholderArtGenerator.CreatePlaceholderSurfaces(256);

        if (ActualWidth > 8 && ActualHeight > 8)
            UpdateRootBounds((float)ActualWidth, (float)ActualHeight);
    }

    private void UpdateRootBounds(float width, float height)
    {
        if (_rootVisual is null || _backgroundVisual is null || _gridRootVisual is null)
            return;

        var size = new Vector2(width, height);
        _rootVisual.Size = size;
        _backgroundVisual.Size = size;
        _gridRootVisual.Size = size;
    }

    public void Update(SpotiSaverConfig config, ArtworkManifest manifest)
    {
        var sanitized = config.Sanitized();
        bool itemsChanged = manifest.Items.Count != _manifest.Items.Count ||
            !manifest.Items.Select(i => i.LocalFilename).SequenceEqual(_manifest.Items.Select(i => i.LocalFilename));

        bool needsGridRebuild = sanitized.Rows != _config.Rows
            || sanitized.TileStyle != _config.TileStyle
            || Math.Abs(sanitized.TileGap - _config.TileGap) > 0.25
            || Math.Abs(sanitized.CornerRadiusRatio - _config.CornerRadiusRatio) > 0.002
            || sanitized.ShowSubtleBorder != _config.ShowSubtleBorder
            || itemsChanged;

        bool intervalChanged = Math.Abs(sanitized.SwapInterval - _config.SwapInterval) > 0.05;

        _config = sanitized;
        _manifest = manifest;

        ApplyBackgroundStyle();

        if (needsGridRebuild && _compositor is not null)
            RebuildGrid(forceRedeck: itemsChanged);

        if (intervalChanged && _isAnimatingGrid)
            RescheduleSwapTimer();
    }

    public void ReloadFromDisk() =>
        Update(SpotiSaverConfig.Load(), ArtworkManifest.Load());

    public void StartMotion()
    {
        if (_isAnimatingGrid)
            return;

        _isAnimatingGrid = true;
        if (_compositor is not null)
            RescheduleSwapTimer();
    }

    public void StopMotion()
    {
        _isAnimatingGrid = false;
        if (_swapTimer is not null)
        {
            _swapTimer.Stop();
            _swapTimer = null;
        }
        UnhookRendering();
    }

    /// <summary>Triggers one immediate tile swap (for testing spring feel live in Settings or preview).</summary>
    public void TriggerSingleSwap() => PerformRandomSwap();

    private void RescheduleSwapTimer()
    {
        _swapTimer?.Stop();
        var interval = Math.Max(1.5, _config.SwapInterval);
        _swapTimer = new DispatcherTimer
        {
            Interval = TimeSpan.FromSeconds(interval)
        };
        _swapTimer.Tick += (_, _) => PerformRandomSwap();
        _swapTimer.Start();
    }

    private void ApplyBackgroundStyle()
    {
        if (_backgroundBrush is not null)
            _backgroundBrush.Color = ResolveBackgroundColor(_config.BackgroundStyle);
    }

    private static Color ResolveBackgroundColor(MosaicBackgroundStyle style) => style switch
    {
        MosaicBackgroundStyle.PureBlack => Color.FromArgb(255, 0, 0, 0),
        MosaicBackgroundStyle.Obsidian => Color.FromArgb(255, 11, 11, 14),
        MosaicBackgroundStyle.WarmCharcoal => Color.FromArgb(255, 19, 19, 22),
        _ => Color.FromArgb(255, 11, 11, 14)
    };

    private int AvailableItemCount =>
        _manifest.Items.Count == 0 ? _placeholderSurfaces.Count : _manifest.Items.Count;

    private void RebuildGrid(bool forceRedeck = false)
    {
        if (_compositor is null || _gridRootVisual is null)
            return;

        float width = (float)ActualWidth;
        float height = (float)ActualHeight;
        if (width <= 12f || height <= 12f)
            return;

        UpdateRootBounds(width, height);

        int rows = Math.Max(2, _config.Rows);
        bool isSquircle = _config.TileStyle == TileVisualStyle.Squircle;

        // Scale spacing proportionally on small preview surfaces so proportions match fullscreen.
        float scaleFactor = MathF.Min(1f, height / 760f);
        float gap = isSquircle ? MathF.Max(3f, (float)_config.TileGap * scaleFactor) : 0f;
        float outerPadding = isSquircle ? gap : 0f;

        float usableHeight = MathF.Max(20f, height - outerPadding * 2f - gap * (rows - 1));
        float tileSize = usableHeight / rows;
        if (tileSize <= 4f)
            return;

        float stride = tileSize + gap;
        int cols = isSquircle
            ? Math.Max(2, (int)MathF.Ceiling((width - outerPadding * 2f + gap) / stride))
            : Math.Max(2, (int)MathF.Ceiling(width / tileSize));

        float totalGridWidth = cols * tileSize + Math.Max(0, cols - 1) * gap;
        float totalGridHeight = rows * tileSize + Math.Max(0, rows - 1) * gap;
        float originX = (width - totalGridWidth) * 0.5f;
        float originY = (height - totalGridHeight) * 0.5f;

        int neededCount = rows * cols;
        float cornerRadius = isSquircle ? tileSize * (float)_config.CornerRadiusRatio : 0f;
        _currentTileSize = tileSize;

        bool countChanged = forceRedeck || neededCount != _tiles.Count || cols != _gridColumns || rows != _gridRows;
        _gridColumns = cols;
        _gridRows = rows;

        if (countChanged)
        {
            _gridRootVisual.Children.RemoveAll();
            _tiles.Clear();

            int poolCount = AvailableItemCount;
            var deck = new List<int>(neededCount);
            if (poolCount > 0)
            {
                while (deck.Count < neededCount)
                {
                    var batch = Enumerable.Range(0, poolCount).ToArray();
                    Shuffle(batch);
                    deck.AddRange(batch);
                }
            }

            for (int i = 0; i < neededCount; i++)
            {
                var node = CreateTileNode();
                node.CurrentRecordIndex = poolCount > 0 ? deck[i] : -1;
                _gridRootVisual.Children.InsertAtTop(node.ContainerVisual);
                _tiles.Add(node);
            }
        }

        // Build shared continuous squircle path geometry for this grid size.
        CompositionPath? squirclePath = isSquircle
            ? SquircleGeometry.CreatePath(tileSize, tileSize, cornerRadius)
            : null;

        var tileSizeVec = new Vector2(tileSize, tileSize);
        var tileCenter = new Vector3(tileSize * 0.5f, tileSize * 0.5f, 0f);

        for (int idx = 0; idx < _tiles.Count; idx++)
        {
            int row = idx / cols;
            int col = idx % cols;
            float x = originX + col * stride;
            float y = originY + row * stride;

            var tile = _tiles[idx];
            tile.ActiveTransition = null;

            tile.ContainerVisual.Size = tileSizeVec;
            tile.ContainerVisual.Offset = new Vector3(x, y, 0f);
            tile.ContainerVisual.TransformMatrix = Matrix4x4.Identity;

            tile.CardVisual.Size = tileSizeVec;
            if (isSquircle && squirclePath is not null)
            {
                var clipGeo = _compositor.CreatePathGeometry(squirclePath);
                tile.CardVisual.Clip = _compositor.CreateGeometricClip(clipGeo);
            }
            else
            {
                tile.CardVisual.Clip = null;
            }

            tile.ImageVisual.Size = tileSizeVec;
            tile.ImageVisual.CenterPoint = tileCenter;
            tile.ImageVisual.Scale = Vector3.One;
            tile.ImageVisual.Opacity = 1f;

            tile.IncomingVisual.Size = tileSizeVec;
            tile.IncomingVisual.CenterPoint = tileCenter;
            tile.IncomingVisual.Scale = Vector3.One;
            tile.IncomingVisual.Opacity = 0f;
            tile.IncomingBrush.Surface = null;

            tile.ShadeVisual.Size = tileSizeVec;
            tile.ShadeVisual.Opacity = 0f;

            tile.RimVisual.Size = tileSizeVec;
            bool showRim = isSquircle && _config.ShowSubtleBorder && squirclePath is not null;
            tile.RimVisual.IsVisible = showRim;
            if (showRim && squirclePath is not null)
            {
                tile.RimShape.Geometry = _compositor.CreatePathGeometry(squirclePath);
            }

            if (tile.CurrentRecordIndex >= 0)
            {
                if (tile.CurrentRecordIndex >= AvailableItemCount && AvailableItemCount > 0)
                    tile.CurrentRecordIndex %= AvailableItemCount;

                var surface = GetOrLoadSurface(tile.CurrentRecordIndex);
                if (surface is not null)
                    tile.ImageBrush.Surface = surface;
            }
        }
    }

    private TileNode CreateTileNode()
    {
        var c = _compositor!;

        var container = c.CreateContainerVisual();
        var card = c.CreateContainerVisual();

        var imageBrush = c.CreateSurfaceBrush();
        imageBrush.Stretch = CompositionStretch.UniformToFill;
        imageBrush.BitmapInterpolationMode = CompositionBitmapInterpolationMode.Linear;

        var imageVisual = c.CreateSpriteVisual();
        imageVisual.Brush = imageBrush;

        var incomingBrush = c.CreateSurfaceBrush();
        incomingBrush.Stretch = CompositionStretch.UniformToFill;
        incomingBrush.BitmapInterpolationMode = CompositionBitmapInterpolationMode.Linear;

        var incomingVisual = c.CreateSpriteVisual();
        incomingVisual.Brush = incomingBrush;
        incomingVisual.Opacity = 0f;

        var shadeVisual = c.CreateSpriteVisual();
        shadeVisual.Brush = _shadeBrush;
        shadeVisual.Opacity = 0f;

        var rimShape = c.CreateSpriteShape();
        rimShape.StrokeBrush = _rimBrush;
        rimShape.StrokeThickness = 1.0f;

        var rimVisual = c.CreateShapeVisual();
        rimVisual.Shapes.Add(rimShape);
        rimVisual.IsVisible = false;

        card.Children.InsertAtTop(imageVisual);
        card.Children.InsertAtTop(incomingVisual);
        card.Children.InsertAtTop(shadeVisual);
        card.Children.InsertAtTop(rimVisual);

        container.Children.InsertAtTop(card);

        return new TileNode
        {
            ContainerVisual = container,
            CardVisual = card,
            ImageVisual = imageVisual,
            ImageBrush = imageBrush,
            IncomingVisual = incomingVisual,
            IncomingBrush = incomingBrush,
            ShadeVisual = shadeVisual,
            RimVisual = rimVisual,
            RimShape = rimShape
        };
    }

    private LoadedImageSurface? GetOrLoadSurface(int recordIndex)
    {
        if (_manifest.Items.Count == 0)
        {
            if (_placeholderSurfaces.Count == 0)
                return null;
            return _placeholderSurfaces[recordIndex % _placeholderSurfaces.Count];
        }

        if (recordIndex < 0 || recordIndex >= _manifest.Items.Count)
            return null;

        var filename = _manifest.Items[recordIndex].LocalFilename;
        if (_surfaceCache.TryGetValue(filename, out var cached))
            return cached;

        var path = SpotiSaverStorage.ArtworkFilePath(filename);
        if (!File.Exists(path))
            return null;

        var surface = LoadedImageSurface.StartLoadFromUri(new Uri(path), new Size(640, 640));
        _surfaceCache[filename] = surface;
        _lruKeys.AddLast(filename);

        while (_lruKeys.Count > MaxCachedSurfaces && _lruKeys.First is { } oldest)
        {
            _lruKeys.RemoveFirst();
            if (_surfaceCache.Remove(oldest.Value, out var evicted))
                evicted.Dispose();
        }

        return surface;
    }

    private void PerformRandomSwap()
    {
        if (_tiles.Count == 0 || _gridRootVisual is null)
            return;

        int poolCount = AvailableItemCount;
        if (poolCount <= 1)
            return;

        var candidates = new List<int>(_tiles.Count);
        for (int i = 0; i < _tiles.Count; i++)
        {
            if (_tiles[i].ActiveTransition is null && (_tiles.Count == 1 || i != _lastSwappedTileIndex))
                candidates.Add(i);
        }
        if (candidates.Count == 0)
            return;

        int tileIndex = candidates[_rng.Next(candidates.Count)];

        var visibleSet = new HashSet<int>();
        foreach (var t in _tiles)
            visibleSet.Add(t.CurrentRecordIndex);

        var unused = new List<int>();
        for (int i = 0; i < poolCount; i++)
        {
            if (!visibleSet.Contains(i))
                unused.Add(i);
        }

        int nextRecordIndex;
        if (unused.Count > 0)
        {
            nextRecordIndex = unused[_rng.Next(unused.Count)];
        }
        else
        {
            int current = _tiles[tileIndex].CurrentRecordIndex;
            var others = Enumerable.Range(0, poolCount).Where(i => i != current).ToList();
            if (others.Count == 0)
                return;
            nextRecordIndex = others[_rng.Next(others.Count)];
        }

        var targetSurface = GetOrLoadSurface(nextRecordIndex);
        if (targetSurface is null)
            return;

        _lastSwappedTileIndex = tileIndex;
        BeginTransition(_tiles[tileIndex], nextRecordIndex, targetSurface);
    }

    private void BeginTransition(TileNode tile, int recordIndex, LoadedImageSurface targetSurface)
    {
        bool reducedMotion = !_uiSettings.AnimationsEnabled;
        var effectiveStyle = reducedMotion ? TileMotionStyle.Crossfade : _config.MotionStyle;
        float direction = _rng.Next(2) == 0 ? 1f : -1f;

        tile.ActiveTransition = new TileTransition
        {
            StartSeconds = 0.0, // Initialized on first VSync tick so frame 0 begins smoothly at t = 0
            TargetRecordIndex = recordIndex,
            TargetSurface = targetSurface,
            Style = effectiveStyle,
            Direction = direction,
            SwappedMidpoint = false
        };

        // Bring flipping tile above neighbors in Composition visual tree order (no z-popping).
        if (_gridRootVisual is not null)
        {
            _gridRootVisual.Children.Remove(tile.ContainerVisual);
            _gridRootVisual.Children.InsertAtTop(tile.ContainerVisual);
        }

        tile.ShadeVisual.Opacity = 0f;
        if (effectiveStyle is TileMotionStyle.Crossfade or TileMotionStyle.SpringScale)
        {
            tile.IncomingBrush.Surface = targetSurface;
            tile.IncomingVisual.Opacity = 0f;
            tile.IncomingVisual.Scale = effectiveStyle == TileMotionStyle.SpringScale
                ? new Vector3(0.92f, 0.92f, 1f)
                : Vector3.One;
        }

        HookRendering();
    }

    private void HookRendering()
    {
        if (_renderingHooked)
            return;
        _renderingHooked = true;
        CompositionTarget.Rendering += OnCompositionRendering;
    }

    private void UnhookRendering()
    {
        if (!_renderingHooked)
            return;
        _renderingHooked = false;
        CompositionTarget.Rendering -= OnCompositionRendering;
    }

    private void OnCompositionRendering(object? sender, object e)
    {
        double now = Stopwatch.GetTimestamp() / (double)Stopwatch.Frequency;
        double speed = Math.Max(0.5, _config.SpringEnergy);
        bool anyActive = false;

        foreach (var tile in _tiles)
        {
            var transition = tile.ActiveTransition;
            if (transition is null)
                continue;

            if (transition.StartSeconds == 0.0)
                transition.StartSeconds = now;

            double elapsed = Math.Max(0.0, (now - transition.StartSeconds) * speed);
            bool finished = ApplyTransitionFrame(tile, transition, elapsed);
            if (finished)
                FinishTransition(tile, transition);
            else
                anyActive = true;
        }

        if (!anyActive)
            UnhookRendering();
    }

    private bool ApplyTransitionFrame(TileNode tile, TileTransition transition, double elapsed)
    {
        bool isSquircle = _config.TileStyle == TileVisualStyle.Squircle;

        switch (transition.Style)
        {
            case TileMotionStyle.SpringFlip:
            {
                var sample = SpringResponse.TileFlip.UnitStep(elapsed);
                double p = sample.Position;

                // Swap cleanly at the 90° edge-on midpoint. Before midpoint: 0 -> +π/2.
                // After midpoint: -π/2 -> 0 so resting state is naturally angle = 0 (identity) with no snap.
                float localAngle;
                if (p < 0.5)
                {
                    localAngle = (float)(p * Math.PI) * transition.Direction;
                }
                else
                {
                    if (!transition.SwappedMidpoint)
                    {
                        transition.SwappedMidpoint = true;
                        tile.ImageBrush.Surface = transition.TargetSurface;
                    }
                    localAngle = (float)((p - 1.0) * Math.PI) * transition.Direction;
                }

                // C2-continuous lift & lighting envelope: sin²(π * clamp(p, 0, 1))
                double clampedP = Math.Clamp(p, 0.0, 1.0);
                double s = Math.Sin(clampedP * Math.PI);
                double smoothBell = s * s;

                float liftScale = isSquircle
                    ? (float)(1.0 + 0.036 * smoothBell)
                    : (float)(1.0 - 0.025 * smoothBell);

                float half = _currentTileSize * 0.5f;
                var toOrigin = Matrix4x4.CreateTranslation(-half, -half, 0f);
                var scaleMat = Matrix4x4.CreateScale(liftScale, liftScale, 1f);
                var rotMat = Matrix4x4.CreateRotationY(localAngle);
                var perspMat = Matrix4x4.Identity;
                perspMat.M34 = -1.0f / 1200.0f;
                var back = Matrix4x4.CreateTranslation(half, half, 0f);

                tile.ContainerVisual.TransformMatrix = toOrigin * scaleMat * rotMat * perspMat * back;

                // Subtle physical lighting falloff as the card turns edge-on.
                tile.ShadeVisual.Opacity = (float)(0.32 * smoothBell);

                return SpringResponse.TileFlip.IsSettled(elapsed, sample);
            }

            case TileMotionStyle.SpringScale:
            {
                var sample = SpringResponse.TilePop.UnitStep(elapsed);
                double p = sample.Position;
                float clampedOpacity = (float)Math.Clamp(p * 1.12, 0.0, 1.0);
                float inScale = (float)(0.92 + 0.08 * p);
                float outScale = (float)(1.0 - 0.045 * Math.Clamp(p, 0.0, 1.0));

                tile.IncomingVisual.Opacity = clampedOpacity;
                tile.IncomingVisual.Scale = new Vector3(inScale, inScale, 1f);
                tile.ImageVisual.Opacity = MathF.Max(0f, 1f - clampedOpacity);
                tile.ImageVisual.Scale = new Vector3(outScale, outScale, 1f);

                return SpringResponse.TilePop.IsSettled(elapsed, sample);
            }

            case TileMotionStyle.Crossfade:
            default:
            {
                double duration = !_uiSettings.AnimationsEnabled ? 0.35 : 0.65;
                double raw = Math.Min(1.0, elapsed / duration);
                double eased = raw * raw * (3.0 - 2.0 * raw);
                tile.IncomingVisual.Opacity = (float)eased;
                return raw >= 1.0;
            }
        }
    }

    private static void FinishTransition(TileNode tile, TileTransition transition)
    {
        tile.CurrentRecordIndex = transition.TargetRecordIndex;
        tile.ActiveTransition = null;
        tile.ContainerVisual.TransformMatrix = Matrix4x4.Identity;
        tile.ImageBrush.Surface = transition.TargetSurface;
        tile.ImageVisual.Scale = Vector3.One;
        tile.ImageVisual.Opacity = 1f;
        tile.IncomingVisual.Opacity = 0f;
        tile.IncomingVisual.Scale = Vector3.One;
        tile.IncomingBrush.Surface = null;
        tile.ShadeVisual.Opacity = 0f;
    }

    private void Shuffle(int[] array)
    {
        for (int i = array.Length - 1; i > 0; i--)
        {
            int j = _rng.Next(i + 1);
            (array[i], array[j]) = (array[j], array[i]);
        }
    }

    private void DisposeSurfaces()
    {
        foreach (var s in _surfaceCache.Values)
            s.Dispose();
        _surfaceCache.Clear();
        _lruKeys.Clear();

        foreach (var p in _placeholderSurfaces)
            p.Dispose();
        _placeholderSurfaces.Clear();
    }
}
