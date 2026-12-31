using System.Net.Sockets;

namespace genhttp.Infrastructure;

public static class KernelTls
{
    private const int TcpLevel = 6;

    private const int TcpUlp = 31;

    // Asks for TLS on a socket that is not connected: a kernel with the tls module refuses because of
    // the missing connection, one without it because it does not know "tls". The list in
    // /proc/sys/net/ipv4/tcp_available_ulp is not visible in every network namespace.
    public static bool IsAvailable()
    {
        using var socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);

        try
        {
            socket.SetRawSocketOption(TcpLevel, TcpUlp, "tls"u8);
            return true;
        }
        catch (SocketException e)
        {
            return e.SocketErrorCode == SocketError.NotConnected;
        }
    }

}
