using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace TTSDashBoard;

/// <summary>Che do thu nghiem qua Wi-Fi: iPhone ket noi TCP toi PC (cong 8765), moi goi = 2 byte do dai (little-endian) + du lieu.
/// Cung cac goi 0x00/0x01/0x02/0x03 nhu Bluetooth; khong can mat khau (chi dung trong mang noi bo de thu nghiem).</summary>
sealed class WifiBoard
{
    public const int Port = 8765;
    public event Action<byte[]>? NavPacket;
    public event Action<string>? Log;
    public event Action<string>? Status;   // noi dung hien thi
    TcpListener? _listener;
    int _clients;

    public static string[] LocalAddresses()
    {
        var list = new List<string>();
        try
        {
            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up) continue;
                if (ni.NetworkInterfaceType is NetworkInterfaceType.Loopback or NetworkInterfaceType.Tunnel) continue;
                foreach (var ua in ni.GetIPProperties().UnicastAddresses)
                {
                    if (ua.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                    var s = ua.Address.ToString();
                    if (s.StartsWith("169.254.")) continue;
                    list.Add(s);
                }
            }
        }
        catch { }
        return list.ToArray();
    }

    public void Start()
    {
        try
        {
            _listener = new TcpListener(IPAddress.Any, Port);
            _listener.Start();
            Status?.Invoke("Wi-Fi sẵn sàng: nhập địa chỉ IP phía trên vào app iPhone (mục \"Thử nghiệm qua Wi-Fi\"), cổng " + Port + ".");
            _ = Task.Run(AcceptLoop);
        }
        catch (Exception ex)
        {
            Status?.Invoke("Không mở được cổng Wi-Fi " + Port + ": " + ex.Message);
        }
    }

    async Task AcceptLoop()
    {
        while (_listener != null)
        {
            try
            {
                var c = await _listener.AcceptTcpClientAsync();
                _ = Task.Run(() => Handle(c));
            }
            catch { break; }
        }
    }

    async Task Handle(TcpClient c)
    {
        c.NoDelay = true;
        var ep = c.Client.RemoteEndPoint?.ToString() ?? "?";
        Interlocked.Increment(ref _clients);
        Log?.Invoke("Wi-Fi: iPhone kết nối từ " + ep);
        Status?.Invoke("iPhone đã kết nối qua Wi-Fi (" + ep + ")");
        try
        {
            using var s = c.GetStream();
            var hdr = new byte[2];
            while (true)
            {
                if (!await ReadExact(s, hdr, 2)) break;
                int len = hdr[0] | (hdr[1] << 8);
                var buf = new byte[len];
                if (len > 0 && !await ReadExact(s, buf, len)) break;
                if (len > 0) NavPacket?.Invoke(buf);
            }
        }
        catch { }
        finally
        {
            c.Dispose();
            if (Interlocked.Decrement(ref _clients) == 0)
                Status?.Invoke("iPhone đã ngắt Wi-Fi. Đang chờ kết nối lại...");
            Log?.Invoke("Wi-Fi: iPhone ngắt kết nối");
        }
    }

    static async Task<bool> ReadExact(NetworkStream s, byte[] buf, int n)
    {
        int got = 0;
        while (got < n)
        {
            int r = await s.ReadAsync(buf.AsMemory(got, n - got));
            if (r <= 0) return false;
            got += r;
        }
        return true;
    }
}
