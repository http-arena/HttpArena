using System.Diagnostics;

// GET /spin/{us}: uneven-cost's costly request. The handler keeps its thread busy
// for us microseconds of the monotonic clock, then answers the number. It runs
// where every other handler runs and neither sleeps nor yields: the profile
// measures where CPU-heavy requests land, so this one has to cost the CPU it
// names. The route takes 0 to 1,000,000 (a second) and refuses anything else.
static class SpinHandler
{
    public static string Spin(int us)
    {
        var end = Stopwatch.GetTimestamp() + us * Stopwatch.Frequency / 1_000_000;
        while (Stopwatch.GetTimestamp() < end) { }
        return us.ToString();
    }
}
