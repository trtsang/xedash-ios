using System.Reflection;
using System.Text.Json;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace TTSDashBoard;

/// <summary>Cua so chinh: WebView2 chay bo gia lap man hinh (code UI that cua firmware, bien dich WebAssembly),
/// con BleBoard nhan du lieu that tu iPhone qua Bluetooth roi chuyen vao man hinh.</summary>
sealed class MainForm : Form
{
    readonly WebView2 _wv = new() { Dock = DockStyle.Fill };
    readonly BleBoard _ble = new();
    readonly WifiBoard _wifi = new();
    string _wifiText = "";
    bool _ready;
    string _status = "starting", _statusText = "Đang khởi động Bluetooth...";

    public MainForm()
    {
        Text = "TTS Dash - Board giả lập trên PC";
        Width = 1500;
        Height = 960;
        StartPosition = FormStartPosition.CenterScreen;
        try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }
        Controls.Add(_wv);
        Load += async (_, _) => await InitAsync();
        FormClosing += (_, _) => _ble.Stop();
    }

    async Task InitAsync()
    {
        try
        {
            var dataDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "TTSDashBoard", "webview");
            var env = await CoreWebView2Environment.CreateAsync(null, dataDir);
            await _wv.EnsureCoreWebView2Async(env);
        }
        catch (Exception ex)
        {
            MessageBox.Show("Không khởi động được WebView2 (thành phần hiển thị của Windows).\n\n" + ex.Message +
                "\n\nHãy cài \"WebView2 Runtime\" (Evergreen) từ trang của Microsoft rồi chạy lại:\nhttps://developer.microsoft.com/microsoft-edge/webview2/",
                "TTS Dash", MessageBoxButtons.OK, MessageBoxIcon.Error);
            Close();
            return;
        }

        _wv.CoreWebView2.WebMessageReceived += (_, e) =>
        {
            try
            {
                using var doc = JsonDocument.Parse(e.WebMessageAsJson);
                var type = doc.RootElement.GetProperty("type").GetString();
                if (type == "ready") { _ready = true; PushState(); }
                else if (type == "setPassword") _ble.SetPasswordLocal(doc.RootElement.GetProperty("value").GetString() ?? "");
            }
            catch { }
        };

        _ble.LoadSettings();
        _ble.NavPacket += b => Post(new { type = "packet", hex = Convert.ToHexString(b) });
        _ble.Log += s => Post(new { type = "log", text = s });
        _ble.ThemeChanged += t => Post(new { type = "theme", value = t });
        _ble.Status += (st, text) =>
        {
            if (st == "password") { PushState(); return; }
            _status = st; _statusText = text;
            PushState();
        };

        _wifi.NavPacket += b => Post(new { type = "packet", hex = Convert.ToHexString(b) });
        _wifi.Log += s => Post(new { type = "log", text = s });
        _wifi.Status += t => { _wifiText = t; PushState(); };
        _wifi.Start();

        // NavigateToString gioi han 2 MB (loi "Value does not fall within the expected range"); trang gio co video chao nen lon hon.
        // Ghi ra thu muc tam roi cho WebView2 doc qua ten mien ao.
        try
        {
            var dir = Path.Combine(Path.GetTempPath(), "TTSDashBoard");
            Directory.CreateDirectory(dir);
            File.WriteAllText(Path.Combine(dir, "simulator.html"), LoadHtml(), new System.Text.UTF8Encoding(false));
            _wv.CoreWebView2.SetVirtualHostNameToFolderMapping("ttsdash.local", dir,
                Microsoft.Web.WebView2.Core.CoreWebView2HostResourceAccessKind.Allow);
            _wv.CoreWebView2.Navigate("https://ttsdash.local/simulator.html");
        }
        catch (Exception ex)
        {
            var html = LoadHtml();
            if (html.Length < 2000000) _wv.NavigateToString(html);
            else MessageBox.Show("Không mở được trang giả lập: " + ex.Message, "TTS Dash", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
        await _ble.StartAsync();
    }

    static string LoadHtml()
    {
        using var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("simulator.html")!;
        using var r = new StreamReader(s);
        return r.ReadToEnd();
    }

    void PushState() => Post(new { type = "state", status = _status, text = _statusText, password = _ble.Password, theme = _ble.Theme,
        wifiText = _wifiText, ips = WifiBoard.LocalAddresses(), port = WifiBoard.Port });

    void Post(object o)
    {
        var json = JsonSerializer.Serialize(o);
        void Send() { if (_ready && _wv.CoreWebView2 != null) _wv.CoreWebView2.PostWebMessageAsJson(json); }
        if (InvokeRequired) BeginInvoke(Send); else Send();
    }
}
