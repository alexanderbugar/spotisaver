namespace SpotiSaver.Core.Physics;

/// <summary>
/// Analytic damped harmonic oscillator spring matching SpotiSaver macOS's SpringResponse math.
/// Evaluates exact position and velocity at any elapsed time without Euler integration drift.
/// </summary>
public readonly record struct SpringResponse
{
    public double Frequency { get; }
    public double Damping { get; }

    public SpringResponse(double frequency, double damping)
    {
        Frequency = Math.Max(0.1, frequency);
        Damping = Math.Max(0.05, damping);
    }

    /// <summary>Smooth, weighty Apple-style card flip: brisk launch with buttery near-critical deceleration.</summary>
    public static readonly SpringResponse TileFlip = new(6.4, 0.94);

    /// <summary>Tactile spring lift during tile turn.</summary>
    public static readonly SpringResponse TileLift = new(10.5, 0.88);

    /// <summary>Crisp Apple Music-esque scale pop on arrival.</summary>
    public static readonly SpringResponse TilePop = new(9.2, 0.86);

    /// <summary>Critically damped settle for calm returns.</summary>
    public static readonly SpringResponse TileSettle = new(12.0, 1.0);

    public readonly record struct Sample(double Position, double Velocity);

    /// <summary>Evaluates unit step response from 0 to 1 at <paramref name="time"/> &gt;= 0.</summary>
    public Sample UnitStep(double time)
    {
        double t = Math.Max(0.0, time);
        double w0 = Frequency;
        double zeta = Damping;
        double decay = Math.Exp(-zeta * w0 * t);

        if (Math.Abs(zeta - 1.0) < 1e-4)
        {
            // Critically damped
            double pos = 1.0 - decay * (1.0 + w0 * t);
            double vel = decay * w0 * w0 * t;
            return new Sample(pos, vel);
        }

        if (zeta < 1.0)
        {
            // Underdamped
            double wd = w0 * Math.Sqrt(1.0 - zeta * zeta);
            double cosT = Math.Cos(wd * t);
            double sinT = Math.Sin(wd * t);
            double ratio = (zeta * w0) / wd;
            double pos = 1.0 - decay * (cosT + ratio * sinT);
            double vel = decay * ((w0 * w0) / wd) * sinT;
            return new Sample(pos, vel);
        }

        // Overdamped
        double root = w0 * Math.Sqrt(zeta * zeta - 1.0);
        double r1 = -zeta * w0 + root;
        double r2 = -zeta * w0 - root;
        double c1 = r2 / (r2 - r1);
        double c2 = -r1 / (r2 - r1);
        double e1 = Math.Exp(r1 * t);
        double e2 = Math.Exp(r2 * t);
        double oPos = 1.0 - (c1 * e1 + c2 * e2);
        double oVel = -(c1 * r1 * e1 + c2 * r2 * e2);
        return new Sample(oPos, oVel);
    }

    public bool IsSettled(double time, Sample sample) =>
        time >= 0.25 &&
        Math.Abs(1.0 - sample.Position) < 0.00025 &&
        Math.Abs(sample.Velocity) < 0.0025;
}
