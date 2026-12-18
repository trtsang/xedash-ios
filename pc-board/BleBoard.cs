using System.Collections.Concurrent;
using System.Text;
using System.Text.Json;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.GenericAttributeProfile;
using Windows.Storage.Streams;

namespace TTSDashBoard;

/// <summary>
/// Gia lap phan BLE cua board TTS Dash tren Windows: quang ba service, nhan goi chi duong/ban do tu iPhone
/// va xu ly cac lenh cau hinh (xac thuc mat khau, doi ten, doi mat khau, giao dien, thong bao) giong het firmware.
/// </summary>
sealed class BleBoard
{
    static readonly Guid ServiceUuid = Guid.Parse("7d5e0001-6b1c-4c1e-9a52-3f1b2f9c0a10");
    static readonly Guid NavUuid = Guid.Parse("7d5e0002-6b1c-4c1e-9a52-3f1b2f9c0a10");
    static readonly Guid CfgUuid = Guid.Parse("7d5e0003-6b1c-4c1e-9a52-3f1b2f9c0a10");

    public event Action<byte[]>? NavPacket;          // goi 0x00/0x01/0x02/0x03 da xac thuc
    public event Action<string>? Log;
    public event Action<string, string>? Status;      // (trang thai, noi dung)
    public event Action<int>? ThemeChanged;

    public string Password { get; private set; } = "0000";
    public string BoardName { get; private set; } = "TTS Dash";
    public int Theme { get; private set; }
    public bool Notify { get; private set; } = true;

    public string Diag { get; private set; } = "";
    GattServiceProvider? _provider;
    readonly ConcurrentDictionary<string, bool> _authed = new();
    readonly ConcurrentDictionary<string, GattSession> _sessions = new();
    readonly string _settingsPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "TTSDashBoard", "settings.json");

    sealed class Settings { public string Password { get; set; } = "0000"; public string Name { get; set; } = "TTS Dash"; public int Theme { get; set; } public bool Notify { get; set; } = true; }

    public void LoadSettings()
    {
        try
        {
            if (!File.Exists(_settingsPath)) return;
            var s = JsonSerializer.Deserialize<Settings>(File.ReadAllText(_settingsPath));
            if (s == null) return;
            Password = string.IsNullOrEmpty(s.Password) ? "0000" : s.Password;
            BoardName = string.IsNullOrEmpty(s.Name) ? "TTS Dash" : s.Name;
            Theme = s.Theme == 1 ? 1 : 0;
            Notify = s.Notify;
        }
        catch { /* bo qua file loi */ }
    }

    void SaveSettings()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(_settingsPath)!);
            File.WriteAllText(_settingsPath, JsonSerializer.Serialize(new Settings { Password = Password, Name = BoardName, Theme = Theme, Notify = Notify }));
        }
        catch { }
    }

    public void SetPasswordLocal(string pw)
    {
        if (pw.Length < 4 || pw.Length > 16) return;
        Password = pw;
        SaveSettings();
    }

    public async Task StartAsync()
    {
        try
        {
            var adapter = await BluetoothAdapter.GetDefaultAsync();
            if (adapter == null)
            {
                Status?.Invoke("error", "Không tìm thấy Bluetooth trên máy tính. Hãy bật Bluetooth hoặc cắm USB Bluetooth.");
                return;
            }
            if (!adapter.IsLowEnergySupported)
            {
                Status?.Invoke("error", "Bluetooth của máy không hỗ trợ BLE (Bluetooth 4.0 trở lên).");
                return;
            }
            var note = adapter.IsPeripheralRoleSupported ? "" : " (cảnh báo: Windows báo adapter không hỗ trợ chế độ peripheral, đang thử vẫn quảng bá)";
            Diag = $"Adapter: peripheral={adapter.IsPeripheralRoleSupported}, central={adapter.IsCentralRoleSupported}, LE={adapter.IsLowEnergySupported}, offload={adapter.IsAdvertisementOffloadSupported}";
            Log?.Invoke(Diag);

            var created = await GattServiceProvider.CreateAsync(ServiceUuid);
            if (created.Error != BluetoothError.Success)
            {
                Status?.Invoke("error", "Không tạo được dịch vụ BLE: " + created.Error + note);
                return;
            }
            _provider = created.ServiceProvider;

            var navParams = new GattLocalCharacteristicParameters
            {
                CharacteristicProperties = GattCharacteristicProperties.Write | GattCharacteristicProperties.WriteWithoutResponse,
                WriteProtectionLevel = GattProtectionLevel.Plain,
                UserDescription = "TTS Dash nav"
            };
            var nav = await _provider.Service.CreateCharacteristicAsync(NavUuid, navParams);
            if (nav.Error != BluetoothError.Success) { Status?.Invoke("error", "Lỗi tạo characteristic nav: " + nav.Error); return; }
            nav.Characteristic.WriteRequested += OnNavWrite;

            var cfgParams = new GattLocalCharacteristicParameters
            {
                CharacteristicProperties = GattCharacteristicProperties.Read | GattCharacteristicProperties.Write,
                ReadProtectionLevel = GattProtectionLevel.Plain,
                WriteProtectionLevel = GattProtectionLevel.Plain,
                UserDescription = "TTS Dash config"
            };
            var cfg = await _provider.Service.CreateCharacteristicAsync(CfgUuid, cfgParams);
            if (cfg.Error != BluetoothError.Success) { Status?.Invoke("error", "Lỗi tạo characteristic config: " + cfg.Error); return; }
            cfg.Characteristic.WriteRequested += OnCfgWrite;
            cfg.Characteristic.ReadRequested += OnCfgRead;

            _provider.AdvertisementStatusChanged += (s, e) =>
            {
                Log?.Invoke("BLE: trạng thái quảng bá = " + e.Status);
                if (e.Status == GattServiceProviderAdvertisementStatus.Started)
                    Status?.Invoke("advertising", "Đang chờ iPhone kết nối. Mở app TTS Dash trên iPhone, chọn board trong danh sách." + note);
                else if (e.Status == GattServiceProviderAdvertisementStatus.Aborted)
                    Status?.Invoke("error", "Quảng bá BLE bị hủy: card Bluetooth của máy không cho phép làm thiết bị phát (peripheral). " + Diag + ". Hãy dùng chế độ Wi-Fi bên dưới.");
            };
            _provider.StartAdvertising(new GattServiceProviderAdvertisingParameters { IsConnectable = true, IsDiscoverable = true });
            Status?.Invoke("advertising", "Đang chờ iPhone kết nối. Mở app TTS Dash trên iPhone, chọn board trong danh sách." + note);
        }
        catch (Exception ex)
        {
            Status?.Invoke("error", "Lỗi Bluetooth: " + ex.Message);
        }
    }

    static byte[] ToBytes(IBuffer buf)
    {
        var r = DataReader.FromBuffer(buf);
        var arr = new byte[buf.Length];
        r.ReadBytes(arr);
        return arr;
    }

    void Track(GattSession s)
    {
        var id = s.DeviceId.Id;
        if (_sessions.TryAdd(id, s))
        {
            s.SessionStatusChanged += (ss, e) =>
            {
                if (e.Status == GattSessionStatus.Closed)
                {
                    _authed.TryRemove(id, out _);
                    _sessions.TryRemove(id, out _);
                    Log?.Invoke("iPhone ngắt kết nối");
                    Status?.Invoke("advertising", "iPhone đã ngắt. Đang chờ kết nối lại...");
                }
            };
            Log?.Invoke("iPhone kết nối");
            Status?.Invoke("connected", "iPhone đã kết nối");
        }
    }

    bool IsAuthed(string id) => _authed.TryGetValue(id, out var a) && a;

    async void OnNavWrite(GattLocalCharacteristic sender, GattWriteRequestedEventArgs args)
    {
        var d = args.GetDeferral();
        try
        {
            var req = await args.GetRequestAsync();
            if (req == null) return;
            var data = ToBytes(req.Value);
            Track(args.Session);
            if (req.Option == GattWriteOption.WriteWithResponse) req.Respond();
            if (!IsAuthed(args.Session.DeviceId.Id))
            {
                Log?.Invoke("Bỏ qua gói chỉ đường: chưa xác thực mật khẩu");
                return;
            }
            NavPacket?.Invoke(data);
        }
        catch (Exception ex) { Log?.Invoke("Lỗi nhận gói: " + ex.Message); }
        finally { d.Complete(); }
    }

    static bool Printable(byte[] a, int from)
    {
        for (int i = from; i < a.Length; i++) if (a[i] < 0x20 || a[i] > 0x7E) return false;
        return true;
    }

    async void OnCfgWrite(GattLocalCharacteristic sender, GattWriteRequestedEventArgs args)
    {
        var d = args.GetDeferral();
        try
        {
            var req = await args.GetRequestAsync();
            if (req == null) return;
            var data = ToBytes(req.Value);
            Track(args.Session);
            if (req.Option == GattWriteOption.WriteWithResponse) req.Respond();
            if (data.Length < 1) return;
            var id = args.Session.DeviceId.Id;
            int al = data.Length - 1;
            switch (data[0])
            {
                case 0x10:
                {
                    bool ok = al > 0 && al < 24 && Printable(data, 1) && Encoding.ASCII.GetString(data, 1, al) == Password;
                    _authed[id] = ok;
                    Log?.Invoke(ok ? "Xác thực: OK" : "Xác thực: SAI MẬT KHẨU");
                    Status?.Invoke("connected", ok ? "iPhone đã kết nối và xác thực" : "iPhone nhập sai mật khẩu");
                    break;
                }
                case 0x11 when IsAuthed(id) && al >= 1 && al <= 20 && Printable(data, 1):
                    BoardName = Encoding.ASCII.GetString(data, 1, al); SaveSettings();
                    Log?.Invoke("Đổi tên board -> \"" + BoardName + "\" (trên PC chỉ lưu lại, tên quảng bá do Windows quyết định)");
                    break;
                case 0x12 when IsAuthed(id) && al >= 4 && al <= 16 && Printable(data, 1):
                    Password = Encoding.ASCII.GetString(data, 1, al); SaveSettings();
                    Log?.Invoke("Đã đổi mật khẩu");
                    Status?.Invoke("password", Password);
                    break;
                case 0x13 when IsAuthed(id) && al >= 1:
                    Theme = data[1] != 0 ? 1 : 0; SaveSettings();
                    Log?.Invoke("Giao diện -> " + (Theme == 1 ? "sáng" : "tối"));
                    ThemeChanged?.Invoke(Theme);
                    break;
                case 0x14 when IsAuthed(id) && al >= 1:
                    Notify = data[1] != 0; SaveSettings();
                    Log?.Invoke("Thông báo -> " + (Notify ? "bật" : "tắt"));
                    break;
                default:
                    if (data[0] != 0x10 && !IsAuthed(id)) Log?.Invoke("Lệnh cấu hình bị từ chối: chưa xác thực");
                    break;
            }
        }
        catch (Exception ex) { Log?.Invoke("Lỗi cấu hình: " + ex.Message); }
        finally { d.Complete(); }
    }

    async void OnCfgRead(GattLocalCharacteristic sender, GattReadRequestedEventArgs args)
    {
        var d = args.GetDeferral();
        try
        {
            var req = await args.GetRequestAsync();
            if (req == null) return;
            Track(args.Session);
            var w = new DataWriter();
            w.WriteBytes(new byte[] { (byte)(IsAuthed(args.Session.DeviceId.Id) ? 1 : 0), (byte)Theme, (byte)(Notify ? 1 : 0) });
            req.RespondWithValue(w.DetachBuffer());
        }
        catch (Exception ex) { Log?.Invoke("Lỗi đọc cấu hình: " + ex.Message); }
        finally { d.Complete(); }
    }

    public void Stop()
    {
        try { _provider?.StopAdvertising(); } catch { }
    }
}
