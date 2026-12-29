// Помощник проверки на Windows (check.ps1): окна, клавиши, мышь, снимки экрана и то, что звучит в колонках.
// Собирает его старый PowerShell, поэтому язык — C# 5: без `$"…"`, `?.` и `=>` вместо тела
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class Desk
{
    delegate bool Look(IntPtr window, IntPtr data);
    [StructLayout(LayoutKind.Sequential)] struct Point { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }

    // Событие мыши и клавиши занимают одно и то же место
    [StructLayout(LayoutKind.Explicit, Size = 40)]
    struct Input
    {
        [FieldOffset(0)] public uint Type;
        [FieldOffset(8)] public int X;
        [FieldOffset(12)] public int Y;
        [FieldOffset(16)] public int Turn;
        [FieldOffset(20)] public uint Mouse;
        [FieldOffset(8)] public ushort Key;
        [FieldOffset(10)] public ushort Letter;
        [FieldOffset(12)] public uint How;
    }

    [DllImport("user32.dll")] static extern bool EnumWindows(Look look, IntPtr data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetProp(IntPtr window, string name);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr window, StringBuilder text, int size);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr window, ref Point point);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern uint SendInput(uint count, Input[] all, int size);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr window, int what, out Rect rect, int size);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr first, IntPtr second);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int how);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr LoadKeyboardLayout(string name, uint how);

    // ---- Окна

    static IntPtr Find(Func<IntPtr, bool> isIt)
    {
        IntPtr found = IntPtr.Zero;
        EnumWindows(delegate(IntPtr window, IntPtr data) { if (!isIt(window)) return true; found = window; return false; }, IntPtr.Zero);
        return found;
    }

    /// Окно программы: отметку на него ставит helper.dll
    public static IntPtr Program() { return Find(delegate(IntPtr window) { return IsWindowVisible(window) && GetProp(window, "CloudPlayer") != IntPtr.Zero; }); }
    public static IntPtr Titled(string text) { return Find(delegate(IntPtr window) { return IsWindowVisible(window) && Title(window).Contains(text); }); }

    public static string Title(IntPtr window)
    {
        StringBuilder text = new StringBuilder(400);
        GetWindowText(window, text, text.Capacity);
        return text.ToString();
    }

    public static uint Owner(IntPtr window) { uint process; GetWindowThreadProcessId(window, out process); return process; }

    public static Rect Place(IntPtr window)
    {
        Rect rect;
        DwmGetWindowAttribute(window, 9, out rect, Marshal.SizeOf(typeof(Rect)));
        return rect;
    }

    /// Вперёд. Windows не даёт фоновой программе выскочить вперёд, но если та только что нажала клавишу — разрешает
    public static bool Front(IntPtr window)
    {
        for (int i = 0; i < 10 && GetForegroundWindow() != window; i++)
        {
            Key(0x87);
            SetForegroundWindow(window);
            Thread.Sleep(100);
        }
        return GetForegroundWindow() == window;
    }

    /// Русская раскладка — как у владельца
    public static void Russian(IntPtr window) { PostMessage(window, 0x50, IntPtr.Zero, LoadKeyboardLayout("00000419", 1)); }

    // ---- Клавиши и мышь

    static void Send(params Input[] all) { SendInput((uint)all.Length, all, Marshal.SizeOf(typeof(Input))); Thread.Sleep(25); }

    static Input Press(int key, bool isUp)
    {
        Input input = new Input();
        input.Type = 1;
        input.Key = (ushort)key;
        // Стрелки, Home, End и кнопки музыки — «дополнительные»
        bool isExtra = key >= 0x21 && key <= 0x28 || key >= 0xAD && key <= 0xB7;
        input.How = (isUp ? 2u : 0u) | (isExtra ? 1u : 0u);
        return input;
    }

    public static void Key(int key, params int[] held)
    {
        foreach (int one in held) Send(Press(one, false));
        Send(Press(key, false));
        Send(Press(key, true));
        foreach (int one in held) Send(Press(one, true));
    }

    public static void Type(string text)
    {
        foreach (char letter in text)
        {
            Input input = new Input();
            input.Type = 1;
            input.Letter = letter;
            input.How = 4;
            Send(input);
            input.How = 6;
            Send(input);
        }
    }

    /// Место — от левого верхнего угла окна без рамки
    public static void Move(IntPtr window, int x, int y)
    {
        Point point = new Point();
        ClientToScreen(window, ref point);
        // Сначала рядом, потом на место: окно должно увидеть движение
        SetCursorPos(point.X + x - 3, point.Y + y - 3);
        Thread.Sleep(40);
        SetCursorPos(point.X + x, point.Y + y);
        Thread.Sleep(80);
    }

    static void Mouse(uint flags, int turn)
    {
        Input input = new Input();
        input.Mouse = flags;
        input.Turn = turn;
        Send(input);
    }

    public static void Click(IntPtr window, int x, int y) { Move(window, x, y); Mouse(2, 0); Mouse(4, 0); }
    public static void RightClick(IntPtr window, int x, int y) { Move(window, x, y); Mouse(8, 0); Mouse(16, 0); }
    public static void Wheel(IntPtr window, int x, int y, int steps) { Move(window, x, y); for (int i = 0; i < Math.Abs(steps); i++) Mouse(0x800, steps > 0 ? -120 : 120); }

    // ---- Снимки

    static Bitmap Picture(IntPtr window)
    {
        Rect rect = Place(window);
        Bitmap picture = new Bitmap(Math.Max(1, rect.Right - rect.Left), Math.Max(1, rect.Bottom - rect.Top), PixelFormat.Format24bppRgb);
        using (Graphics to = Graphics.FromImage(picture)) to.CopyFromScreen(rect.Left, rect.Top, 0, 0, picture.Size);
        return picture;
    }

    public static void Shot(IntPtr window, string file)
    {
        using (Bitmap picture = Picture(window))
        using (EncoderParameters how = new EncoderParameters(1))
        {
            how.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 88L);
            picture.Save(file, ImageCodecInfo.GetImageEncoders().First(delegate(ImageCodecInfo one) { return one.MimeType == "image/jpeg"; }), how);
        }
    }

    /// Яркость точки окна, 0…255
    public static int Dot(IntPtr window, int x, int y)
    {
        Rect at = Place(window);
        using (Bitmap picture = new Bitmap(1, 1))
        using (Graphics canvas = Graphics.FromImage(picture))
        {
            canvas.CopyFromScreen(at.Left + x, at.Top + y, 0, 0, picture.Size);
            return picture.GetPixel(0, 0).G;
        }
    }

    /// Сколько в окне разных цветов: у пустого — один-два, у нарисованного — десятки
    public static int Colors(IntPtr window)
    {
        using (Bitmap picture = Picture(window))
        using (Bitmap small = new Bitmap(120, 80))
        {
            using (Graphics to = Graphics.FromImage(small)) { to.InterpolationMode = InterpolationMode.NearestNeighbor; to.DrawImage(picture, 0, 0, 120, 80); }
            HashSet<int> seen = new HashSet<int>();
            for (int x = 0; x < 120; x++) for (int y = 0; y < 80; y++) seen.Add(small.GetPixel(x, y).ToArgb());
            return seen.Count;
        }
    }

    /// Насколько окно светлое: 0 — чёрное, 1 — белое
    public static double Light(IntPtr window)
    {
        using (Bitmap picture = Picture(window))
        {
            double sum = 0;
            int count = 0;
            for (int x = 5; x < picture.Width; x += 23) for (int y = 5; y < picture.Height; y += 23) { sum += picture.GetPixel(x, y).GetBrightness(); count++; }
            return sum / count;
        }
    }
}

/// То, что звучит в колонках: слушаем сам выход звука, микрофон не нужен
public static class Ear
{
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class Devices { }

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDevices
    {
        [PreserveSig] int EnumAudioEndpoints(int flow, int state, out IDeviceList all);
        [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDevice
    {
        [PreserveSig] int Activate(ref Guid id, int context, IntPtr options, [MarshalAs(UnmanagedType.IUnknown)] out object result);
        [PreserveSig] int OpenPropertyStore(int mode, out IntPtr store);
        [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
    }

    [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDeviceList
    {
        [PreserveSig] int GetCount(out uint count);
        [PreserveSig] int Item(uint number, out IDevice device);
    }

    // Выбор колонок из параметров Windows. Microsoft его не описывает, но им пользуются все переключатели звука; нужен он только проверке
    [ComImport, Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9")] class Choice { }

    [ComImport, Guid("F8679F50-850A-41CF-9C72-430F290290C8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IChoice
    {
        void GetMixFormat(); void GetDeviceFormat(); void ResetDeviceFormat(); void SetDeviceFormat(); void GetProcessingPeriod(); void SetProcessingPeriod();
        void GetShareMode(); void SetShareMode(); void GetPropertyValue(); void SetPropertyValue();
        [PreserveSig] int SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string id, int role);
        [PreserveSig] int SetEndpointVisibility([MarshalAs(UnmanagedType.LPWStr)] string id, int isVisible);
    }

    [ComImport, Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IClient
    {
        [PreserveSig] int Initialize(int mode, uint flags, long duration, long period, IntPtr format, IntPtr session);
        [PreserveSig] int GetBufferSize(out uint frames);
        [PreserveSig] int GetStreamLatency(out long latency);
        [PreserveSig] int GetCurrentPadding(out uint frames);
        [PreserveSig] int IsFormatSupported(int mode, IntPtr format, out IntPtr closest);
        [PreserveSig] int GetMixFormat(out IntPtr format);
        [PreserveSig] int GetDevicePeriod(out long usual, out long least);
        [PreserveSig] int Start();
        [PreserveSig] int Stop();
        [PreserveSig] int Reset();
        [PreserveSig] int SetEventHandle(IntPtr handle);
        [PreserveSig] int GetService(ref Guid id, [MarshalAs(UnmanagedType.IUnknown)] out object service);
    }

    [ComImport, Guid("C8ADBD64-E71E-48A0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ICapture
    {
        [PreserveSig] int GetBuffer(out IntPtr data, out uint frames, out uint flags, out ulong position, out ulong time);
        [PreserveSig] int ReleaseBuffer(uint frames);
        [PreserveSig] int GetNextPacketSize(out uint frames);
    }

    [DllImport("winmm.dll")] static extern uint waveOutGetNumDevs();
    public static uint Count { get { return waveOutGetNumDevs(); } }
    public static int Rate;

    /// Все включённые колонки
    public static string[] All()
    {
        IDeviceList list;
        uint count;
        Must(((IDevices)new Devices()).EnumAudioEndpoints(0, 1, out list), "список колонок");
        Must(list.GetCount(out count), "список колонок");
        string[] all = new string[count];
        for (uint i = 0; i < count; i++) { IDevice device; Must(list.Item(i, out device), "список колонок"); Must(device.GetId(out all[i]), "номер колонок"); }
        return all;
    }

    /// Те, что выбраны в Windows
    public static string Chosen()
    {
        IDevice device;
        string id;
        Must(((IDevices)new Devices()).GetDefaultAudioEndpoint(0, 0, out device), "нет колонок");
        Must(device.GetId(out id), "номер колонок");
        return id;
    }

    public static void Choose(string id) { for (int role = 0; role < 3; role++) Must(((IChoice)new Choice()).SetDefaultEndpoint(id, role), "выбор колонок"); }
    public static void Plug(string id, bool isOn) { Must(((IChoice)new Choice()).SetEndpointVisibility(id, isOn ? 1 : 0), "включение колонок"); }

    static void Must(int result, string what) { if (result < 0) throw new Exception(what + ": 0x" + result.ToString("X8")); }

    /// Записать левый канал того, что звучит. Первые мгновения выбрасываем: виртуальная карта отдаёт в них остаток прошлого звука
    public static float[] Record(int milliseconds)
    {
        const int Old = 300;
        IDevice device;
        object made;
        IntPtr format;
        Guid client = new Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2"), capture = new Guid("C8ADBD64-E71E-48A0-A4DE-185C395CD317");
        Must(((IDevices)new Devices()).GetDefaultAudioEndpoint(0, 0, out device), "нет колонок");
        Must(device.Activate(ref client, 23, IntPtr.Zero, out made), "колонки не открылись");
        IClient sound = (IClient)made;
        Must(sound.GetMixFormat(out format), "формат колонок");
        int channels = Marshal.ReadInt16(format, 2), bits = Marshal.ReadInt16(format, 14);
        Rate = Marshal.ReadInt32(format, 4);
        if (bits != 32) throw new Exception("колонки ждут " + bits + " бит, а не 32");
        Must(sound.Initialize(0, 0x20000, 20000000, 0, format, IntPtr.Zero), "запись с колонок");
        Must(sound.GetService(ref capture, out made), "запись с колонок");
        ICapture ear = (ICapture)made;
        List<float> all = new List<float>();
        float[] part = new float[0];
        System.Diagnostics.Stopwatch clock = System.Diagnostics.Stopwatch.StartNew();
        Must(sound.Start(), "запись с колонок");
        while (clock.ElapsedMilliseconds < milliseconds + Old)
        {
            uint frames, flags;
            ulong position, time;
            IntPtr data;
            Thread.Sleep(5);
            while (ear.GetNextPacketSize(out frames) >= 0 && frames > 0)
            {
                Must(ear.GetBuffer(out data, out frames, out flags, out position, out time), "кусок записи");
                int count = (int)frames * channels;
                if (part.Length < count) part = new float[count];
                Marshal.Copy(data, part, 0, count);
                for (int i = 0; i < count; i += channels) all.Add((flags & 2) != 0 ? 0 : part[i]);
                ear.ReleaseBuffer(frames);
            }
        }
        sound.Stop();
        return all.Skip(Rate * Old / 1000).ToArray();
    }

    // ---- Только для пробы: запись с заметками о каждой странности
    [ComImport, Guid("F294ACFC-3146-4483-A7BF-ADDCA7C260E2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IRender { [PreserveSig] int GetBuffer(uint frames, out IntPtr data); [PreserveSig] int ReleaseBuffer(uint frames, uint flags); }
    static IClient quiet;
    /// Другая программа держит карту: играет тишину
    public static void Quiet(bool isOn)
    {
        if (!isOn) { if (quiet != null) { quiet.Stop(); Marshal.ReleaseComObject(quiet); } quiet = null; return; }
        IDevice device; object made; IntPtr format; uint size; IntPtr data; Guid client = new Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2"), render = new Guid("F294ACFC-3146-4483-A7BF-ADDCA7C260E2");
        Must(((IDevices)new Devices()).GetDefaultAudioEndpoint(0, 0, out device), "нет колонок"); Must(device.Activate(ref client, 23, IntPtr.Zero, out made), "тишина"); quiet = (IClient)made;
        Must(quiet.GetMixFormat(out format), "тишина"); Must(quiet.Initialize(0, 0, 4000000, 0, format, IntPtr.Zero), "тишина"); Must(quiet.GetBufferSize(out size), "тишина"); Must(quiet.GetService(ref render, out made), "тишина");
        IRender writer = (IRender)made; Must(writer.GetBuffer(size, out data), "тишина"); Must(writer.ReleaseBuffer(size, 2), "тишина"); Must(quiet.Start(), "тишина");
    }
    public static List<string> Notes = new List<string>();
    public static float[] Sound = new float[0];
    public static string Marks = "";
    static Thread worker; static System.Diagnostics.Stopwatch since;
    public static void Begin(int milliseconds) { Marks = ""; Notes.Clear(); Sound = new float[0]; since = System.Diagnostics.Stopwatch.StartNew(); worker = new Thread(delegate() { try { Watch(milliseconds); } catch (Exception e) { Notes.Add("не записалось: " + e.Message); } }); worker.Start(); }
    public static void Mark(string what) { Marks += what + " " + since.ElapsedMilliseconds + " мс; "; }
    public static void End() { worker.Join(); }
    static void Watch(int milliseconds)
    {
        IDevice device; object made; IntPtr format; Guid client = new Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2"), capture = new Guid("C8ADBD64-E71E-48A0-A4DE-185C395CD317");
        Must(((IDevices)new Devices()).GetDefaultAudioEndpoint(0, 0, out device), "нет колонок"); Must(device.Activate(ref client, 23, IntPtr.Zero, out made), "колонки не открылись");
        IClient sound = (IClient)made; Must(sound.GetMixFormat(out format), "формат"); int channels = Marshal.ReadInt16(format, 2); Rate = Marshal.ReadInt32(format, 4);
        Must(sound.Initialize(0, 0x20000, 20000000, 0, format, IntPtr.Zero), "запись"); Must(sound.GetService(ref capture, out made), "запись"); ICapture ear = (ICapture)made;
        List<float> all = new List<float>(); float[] part = new float[0]; ulong next = 0; long before = 0; int packets = 0; bool wasLoud = false; Must(sound.Start(), "запись");
        Notes.Add(Rate + " Гц, каналов " + channels);
        while (since.ElapsedMilliseconds < milliseconds)
        {
            uint frames, flags; ulong position, time; IntPtr data; Thread.Sleep(1);
            while (ear.GetNextPacketSize(out frames) >= 0 && frames > 0)
            {
                ear.GetBuffer(out data, out frames, out flags, out position, out time);
                long now = since.ElapsedMilliseconds; int count = (int)frames * channels; if (part.Length < count) part = new float[count]; Marshal.Copy(data, part, 0, count);
                double most = 0; for (int i = 0; i < count; i += channels) { float one = (flags & 2) != 0 ? 0 : part[i]; all.Add(one); most = Math.Max(most, Math.Abs(one)); }
                bool isLoud = most > 0.02;
                if (packets > 0 && now - before > 40) Notes.Add(string.Format("{0}: куски не шли {1} мс, место +{2}", now, now - before, (long)position - (long)next));
                if (packets == 0 || isLoud != wasLoud) Notes.Add(string.Format("{0}: {1}{2}", now, isLoud ? "звук" : "тишина", (flags & 2) != 0 ? " (пометка)" : ""));
                wasLoud = isLoud; before = now; next = position + frames; packets++; ear.ReleaseBuffer(frames);
            }
        }
        sound.Stop(); Marshal.ReleaseComObject(sound); Sound = all.ToArray(); Notes.Add("кусков " + packets + ", записано " + all.Count * 1000L / Rate + " мс из " + milliseconds);
    }

    /// Самый громкий отсчёт
    public static double Loudest(float[] sound) { double most = 0; foreach (float one in sound) most = Math.Max(most, Math.Abs(one)); return most; }

    /// Тон играет ровно? Делим запись на кусочки по 10 мс: в каждом громкость и фаза должны быть такими, как обещает частота.
    /// Ответ: сколько кусочков звучит, какая у них частота и в скольких местах звук рвётся
    public static double[] Tone(float[] sound, double frequency)
    {
        int size = Rate / 100, count = sound.Length / size;
        double[] volume = new double[count], phase = new double[count];
        for (int block = 0; block < count; block++)
        {
            double real = 0, imaginary = 0;
            for (int i = 0; i < size; i++)
            {
                long at = (long)block * size + i;
                double angle = 2 * Math.PI * frequency * at / Rate, window = 0.5 - 0.5 * Math.Cos(2 * Math.PI * (i + 0.5) / size);
                real += sound[at] * window * Math.Cos(angle);
                imaginary -= sound[at] * window * Math.Sin(angle);
            }
            volume[block] = Math.Sqrt(real * real + imaginary * imaginary) * 4 / size;
            phase[block] = Math.Atan2(imaginary, real);
        }
        double[] sorted = volume.Where(delegate(double one) { return one > 0.005; }).OrderBy(delegate(double one) { return one; }).ToArray();
        if (sorted.Length == 0) return new double[] { 0, 0, 0, 0 };
        double usual = sorted[sorted.Length / 2], drift = 0;
        int heard = 0, broken = 0, pairs = 0;
        List<double> steps = new List<double>();
        for (int block = 0; block < count; block++) if (volume[block] > usual / 2) heard++;
        for (int block = 1; block < count; block++) if (volume[block] > usual / 2 && volume[block - 1] > usual / 2) steps.Add(Turn(phase[block] - phase[block - 1]));
        if (steps.Count > 0) drift = steps.OrderBy(delegate(double one) { return one; }).ElementAt(steps.Count / 2);
        // Первый и последний кусочки — разгон и затухание, их не считаем
        for (int block = 2; block < count - 1; block++)
        {
            if (volume[block - 1] < usual / 2 && volume[block] < usual / 2) continue;
            pairs++;
            if (Math.Abs(volume[block] - volume[block - 1]) > usual * 0.2 || Math.Abs(Turn(phase[block] - phase[block - 1] - drift)) > 0.25) broken++;
        }
        return new double[] { (double)heard / count, frequency + drift * Rate / size / (2 * Math.PI), broken, usual };
    }

    static double Turn(double angle) { while (angle > Math.PI) angle -= 2 * Math.PI; while (angle < -Math.PI) angle += 2 * Math.PI; return angle; }
}
