using Framework;
using Framework.Exceptions;
using Framework.Utility;

try
{
	Config config = new("config.json");

	string? threads = Environment.GetEnvironmentVariable("THREADS");

	if (threads != null)
	{
		int value = int.Parse(threads);

		if (value > 8)
		{
			config.OverrideConfiguration("threadCount", value - 8);
		}
	}

	threads = Environment.GetEnvironmentVariable("H2THREADS");

	if (threads != null)
	{
		// TODO: HTTP/2.0
	}

	if (OperatingSystem.IsLinux())
	{
		config.OverrideConfiguration("$[]WebFramework.HTTPS.useHTTPS", true);
	}

	WebFramework server = new(config);

	server.Start(true, (ushort port) => Console.WriteLine("Server is running..."));
}
catch (WebFrameworkException e)
{
	Console.WriteLine(e.Message);
}
