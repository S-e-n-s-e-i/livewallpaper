#include <windows.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.System.h>
#include <winrt/Windows.UI.Composition.h>
#include <winrt/Windows.UI.Composition.Desktop.h>
#include <winrt/Windows.Media.Core.h>
#include <winrt/Windows.Media.Playback.h>
#include <windows.ui.composition.interop.h>
#include <DispatcherQueue.h>
#include <thread>
#include <string>
#include <fstream>
#include <shellapi.h>
#include <set>
#include <dwmapi.h>
#pragma comment(lib, "dwmapi.lib")// for removing unwanted icons from taskbar
#pragma comment(lib, "shell32.lib")
#include <vector>
//gdi++ for encoding hicon to png
#include <gdiplus.h>
#pragma comment(lib, "gdiplus.lib")
using namespace Gdiplus;
ULONG_PTR gdiplusToken;


// --- UNDOCUMENTED WINDOWS API STRUCTURES ---
enum WINDOWCOMPOSITIONATTRIB {
    WCA_ACCENT_POLICY = 19
};

enum ACCENT_STATE {
    ACCENT_DISABLED = 0,
    ACCENT_ENABLE_GRADIENT = 1,
    ACCENT_ENABLE_TRANSPARENTGRADIENT = 2,
    ACCENT_ENABLE_BLURBEHIND = 3,
    ACCENT_ENABLE_ACRYLICBLURBEHIND = 4
};

struct ACCENT_POLICY {
    ACCENT_STATE AccentState;
    DWORD AccentFlags;
    DWORD GradientColor;
    DWORD AnimationId;
};

struct WINCOMPATTRDATA {
    WINDOWCOMPOSITIONATTRIB Attribute;
    PVOID pData;
    ULONG DataSize;
};

typedef BOOL(WINAPI* pSetWindowCompositionAttribute)(HWND, WINCOMPATTRDATA*);

// --- GLOBAL VARIABLES ---
winrt::Windows::Media::Playback::MediaPlayer* g_player = nullptr;
bool g_isPaused = false; // Tracks the automatic sleep state
bool g_isManuallyPaused = false; // Tracks the Flutter override lock!


using namespace winrt;
using namespace Windows::Foundation;
using namespace Windows::Media::Core;
using namespace Windows::Media::Playback;
using namespace Windows::UI::Composition;

LRESULT CALLBACK WindowProc(HWND hwnd, UINT uMsg, WPARAM wParam, LPARAM lParam) {
    switch (uMsg) {
    case WM_ERASEBKGND:
        return 1;
    case WM_DESTROY:
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(hwnd, uMsg, wParam, lParam);
}

void ScanAppsAndSaveJson(); // Forward declaration of the master function that scans apps and saves JSON

// --- THE SMART RESOURCE MONITOR (HEARTBEAT TIMER) ---
VOID CALLBACK ResourceMonitorTimer(HWND hwnd, UINT uMsg, UINT_PTR idEvent, DWORD dwTime) {
    if (g_player == nullptr) return;

    // THE FIX: If the user manually paused via Flutter, the timer goes to sleep!
    if (g_isManuallyPaused) return;

    // 1. Exactly what window is the user looking at right this millisecond?
    HWND fgWindow = GetForegroundWindow();
    if (!fgWindow) return;

    wchar_t className[256];
    GetClassNameW(fgWindow, className, 256);

    // 2. Are they looking at the Desktop?
    if (wcscmp(className, L"Progman") == 0 || wcscmp(className, L"WorkerW") == 0) {
        if (g_isPaused) {
            g_player->Play();
            g_isPaused = false;
       
        }
        return;
    }

    // 3. Measure the window
    RECT rect;
    if (GetWindowRect(fgWindow, &rect)) {
        int width = rect.right - rect.left;
        int height = rect.bottom - rect.top;

        int screenWidth = GetSystemMetrics(SM_CXSCREEN);
        int screenHeight = GetSystemMetrics(SM_CYSCREEN);

        // 4. THE KILL SWITCH: If the window covers the whole screen, Pause!
        if (width >= screenWidth/1.5 && height >= screenHeight/1.5) {
            if (!g_isPaused) {
                g_player->Pause();
                g_isPaused = true;
            }
        }
        else {
            if (g_isPaused) {
                g_player->Play();
                g_isPaused = false;
            }
        }
    }
}
// --- THE INTANGIBLE PHANTOM TASKBAR FIX ---
void ToggleNativeTaskbar(bool show) {
    HWND taskbar = FindWindowW(L"Shell_TrayWnd", NULL);
    HWND startButton = FindWindowW(L"Button", L"Start");
    if (!taskbar) return;

    APPBARDATA abd;
    abd.cbSize = sizeof(APPBARDATA);
    abd.hWnd = taskbar;

    if (show) {
        // 1. Tell Windows we need the screen space back for the taskbar
        abd.lParam = ABS_ALWAYSONTOP;
        SHAppBarMessage(ABM_SETSTATE, &abd);

        // 2. Strip the Phantom flags so it becomes visible and clickable again
        LONG_PTR exStyle = GetWindowLongPtr(taskbar, GWL_EXSTYLE);
        SetWindowLongPtr(taskbar, GWL_EXSTYLE, exStyle & ~WS_EX_LAYERED & ~WS_EX_TRANSPARENT);

        if (startButton) {
            LONG_PTR btnExStyle = GetWindowLongPtr(startButton, GWL_EXSTYLE);
            SetWindowLongPtr(startButton, GWL_EXSTYLE, btnExStyle & ~WS_EX_LAYERED & ~WS_EX_TRANSPARENT);
        }

        // 3. Show it natively
        ShowWindow(taskbar, SW_SHOW);
        if (startButton) ShowWindow(startButton, SW_SHOW);
    }
    else {
        // 1. THE TRICK: Tell Windows to Auto-Hide! This perfectly expands your maximized apps to 100% full screen.
        abd.lParam = ABS_AUTOHIDE;
        SHAppBarMessage(ABM_SETSTATE, &abd);

        // 2. THE PHANTOM BLIND: Make the taskbar 100% invisible AND click-through!
        LONG_PTR exStyle = GetWindowLongPtr(taskbar, GWL_EXSTYLE);
        SetWindowLongPtr(taskbar, GWL_EXSTYLE, exStyle | WS_EX_LAYERED | WS_EX_TRANSPARENT);
        SetLayeredWindowAttributes(taskbar, 0, 0, LWA_ALPHA);

        if (startButton) {
            LONG_PTR btnExStyle = GetWindowLongPtr(startButton, GWL_EXSTYLE);
            SetWindowLongPtr(startButton, GWL_EXSTYLE, btnExStyle | WS_EX_LAYERED | WS_EX_TRANSPARENT);
            SetLayeredWindowAttributes(startButton, 0, 0, LWA_ALPHA);
        }

        // 3. Hide it normally (Even if Explorer overrides this, the Phantom blind prevents you from seeing it!)
        ShowWindow(taskbar, SW_HIDE);
        if (startButton) ShowWindow(startButton, SW_HIDE);
    }
}

// --- THE GLASS TOGGLE HELPER ---
void SetWindowGlass(HWND hwnd, bool enableGlass) {
    HMODULE hUser = GetModuleHandleW(L"user32.dll");
    if (hUser) {
        pSetWindowCompositionAttribute SetWindowCompositionAttribute =
            (pSetWindowCompositionAttribute)GetProcAddress(hUser, "SetWindowCompositionAttribute");

        if (SetWindowCompositionAttribute) {
            ACCENT_POLICY policy;
            if (enableGlass) {
                // Apply Pure Glass
                policy = { ACCENT_ENABLE_TRANSPARENTGRADIENT, 2, 0, 0 };
            }
            else {
                // Restore Solid Background
                policy = { ACCENT_DISABLED, 0, 0, 0 };
            }
            WINCOMPATTRDATA data = { WCA_ACCENT_POLICY, &policy, sizeof(ACCENT_POLICY) };
            SetWindowCompositionAttribute(hwnd, &data);
        }
    }
}
// --- UI STATE DETECTOR ---
// Checks if the Flutter app is currently open
bool IsFlutterAlive() {
    // Looks for the specific Win32 class that Flutter uses for its windows
    HWND flutterWindow = FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", NULL);
    return (flutterWindow != NULL);
}
// --- PHASE 2: THE APP RADAR ---

// 1. The Alt-Tab Filter: Ignores invisible, cloaked, and background system processes
// 1. The Alt-Tab Filter (FAST-PATH OPTIMIZED)
BOOL IsAltTabWindow(HWND hwnd) {
    // --- FAST PATH: Do the cheapest checks first! ---
    // Instantly drops ~1,950 invisible/system background windows in 1 microsecond.
    if (!IsWindowVisible(hwnd)) return FALSE;
    if (GetWindowTextLengthW(hwnd) == 0) return FALSE;

    LONG exStyle = GetWindowLong(hwnd, GWL_EXSTYLE);
    if (exStyle & WS_EX_TOOLWINDOW) return FALSE;

    // --- HEAVY PATH: Only the ~10-20 actually visible apps make it this far ---
    // Now we can safely do the heavy cross-process checks without spiking the CPU!
    int cloaked = 0;
    DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloaked, sizeof(cloaked));
    if (cloaked != 0) return FALSE;

    HWND hwndWalk = GetAncestor(hwnd, GA_ROOTOWNER);
    HWND hwndTry = GetLastActivePopup(hwndWalk);
    while (hwndTry != hwndWalk) {
        if (IsWindowVisible(hwndTry)) break;
        hwndWalk = hwndTry;
        hwndTry = GetLastActivePopup(hwndWalk);
    }
    if (hwndWalk != hwnd) return FALSE;

    // --- THE CLASS BLACKLIST ---
    wchar_t className[256];
    GetClassNameW(hwnd, className, 256);
    if (wcscmp(className, L"Progman") == 0 ||
        wcscmp(className, L"WorkerW") == 0 ||
        wcscmp(className, L"Shell_TrayWnd") == 0 ||
        wcscmp(className, L"FLUTTER_RUNNER_WIN32_WINDOW") == 0 ||
        wcscmp(className, L"wallpaper_ui") == 0 ||
        wcscmp(className, L"Windows.UI.Core.CoreWindow") == 0) {
        return FALSE;
    }

    // --- THE TITLE BLACKLIST (Optimized) ---
    wchar_t title[512];
    GetWindowTextW(hwnd, title, 512);
    // Use raw wcscmp to avoid slow std::wstring heap allocations
    if (wcscmp(title, L"Windows Input Experience") == 0 ||
        wcscmp(title, L"Program Manager") == 0) {
        return FALSE;
    }

    return TRUE;
}

// 2. Data Structure for the Apps
struct AppWindow {
    HWND hwnd;
    std::wstring title;
};
std::vector<AppWindow> g_openApps;

// 3. The Scanner Callback
BOOL CALLBACK EnumWindowsProc(HWND hwnd, LPARAM lParam) {
    if (IsAltTabWindow(hwnd)) {
        wchar_t title[512];
        GetWindowTextW(hwnd, title, 512);
        g_openApps.push_back({ hwnd, std::wstring(title) });
    }
    return TRUE;
}
// --- THE SMART RADAR THREAD ---
    // --- THE SMART RADAR THREAD ---
void StartRadarThread() {
    while (true) {
        // 1. Context Check: Is the user actually looking at the UI?
        if (IsFlutterAlive()) {
            // Flutter is running! Call the master function once.
            ScanAppsAndSaveJson();
        }

        // 2. THE REAL SLEEP
        // Pauses the thread for 1 full second.
        Sleep(1000);
    }
}


// 1. Finds the specific internal ID for the PNG encoder in Windows
int GetEncoderClsid(const WCHAR* format, CLSID* pClsid) {
    UINT num = 0; UINT size = 0;
    GetImageEncodersSize(&num, &size);
    if (size == 0 || num == 0 || size < (num * sizeof(ImageCodecInfo))) return -1;

    ImageCodecInfo* pImageCodecInfo = (ImageCodecInfo*)(malloc(size));
    if (pImageCodecInfo == NULL) return -1;

    GetImageEncoders(num, size, pImageCodecInfo);
    for (UINT j = 0; j < num; ++j) {
        if (wcscmp(pImageCodecInfo[j].MimeType, format) == 0) {
            *pClsid = pImageCodecInfo[j].Clsid;
            free(pImageCodecInfo);
            return j;
        }
    }
    free(pImageCodecInfo);
    return -1;
}

// 2. Grabs an HICON from a window and saves it as a PNG file
std::string SaveIconAsPng(HWND hwnd, std::string folderPath) {
    // Try to get the Large icon, then Small icon, then Class icon
    HICON hIcon = (HICON)SendMessageW(hwnd, WM_GETICON, ICON_BIG, 0);
    if (!hIcon) hIcon = (HICON)SendMessageW(hwnd, WM_GETICON, ICON_SMALL, 0);
    if (!hIcon) hIcon = (HICON)GetClassLongPtrW(hwnd, GCLP_HICON);

    if (!hIcon) return ""; // No icon found

    // Convert HICON to GDI+ Bitmap
    Bitmap bitmap(hIcon);
    CLSID pngClsid;
    GetEncoderClsid(L"image/png", &pngClsid);

    std::string filePath = folderPath + "\\" + std::to_string((uintptr_t)hwnd) + ".png";

    // Convert string path to Wide string for GDI+
    int size_needed = MultiByteToWideChar(CP_UTF8, 0, &filePath[0], (int)filePath.size(), NULL, 0);
    std::wstring wPath(size_needed, 0);
    MultiByteToWideChar(CP_UTF8, 0, &filePath[0], (int)filePath.size(), &wPath[0], size_needed);

    Status status = bitmap.Save(wPath.c_str(), &pngClsid, NULL);
    return (status == Ok) ? filePath : "";
}

// 4. The JSON Builder
// Global caches to prevent unnecessary CPU/Disk usage
std::set<HWND> g_cachedIcons;
size_t g_lastAppCount = 0;
std::string g_lastJson = "";

// --- FULLSCREEN DETECTOR ---
// --- UPGRADED FULLSCREEN DETECTOR ---
// Intelligently checks Window Styles to separate Maximized apps from True Fullscreen apps
bool IsForegroundFullscreen() {
    HWND fgHwnd = GetForegroundWindow();
    if (!fgHwnd || fgHwnd == GetDesktopWindow() || fgHwnd == GetShellWindow()) {
        return false;
    }

    // 1. THE FIX: Look at the Window's DNA
    LONG style = GetWindowLong(fgHwnd, GWL_STYLE);

    // 2. If the window still has a Title Bar (WS_CAPTION), it is just Maximized. Do NOT hide the dock!
    if (style & WS_CAPTION) {
        return false;
    }

    // 3. If it has no Title Bar, check if its dimensions actually cover the whole screen
    RECT rcApp;
    GetWindowRect(fgHwnd, &rcApp);

    HMONITOR hMonitor = MonitorFromWindow(fgHwnd, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi = { sizeof(mi) };
    if (GetMonitorInfo(hMonitor, &mi)) {
        if (rcApp.left <= mi.rcMonitor.left &&
            rcApp.top <= mi.rcMonitor.top &&
            rcApp.right >= mi.rcMonitor.right &&
            rcApp.bottom >= mi.rcMonitor.bottom) {
            return true; // True Borderless Fullscreen!
        }
    }
    return false;
}

void ScanAppsAndSaveJson() {
    g_openApps.clear();
    EnumWindows(EnumWindowsProc, 0);

    // OPTIMIZATION 1: If the exact same number of apps are open, and the JSON hasn't changed, do nothing!
    // (This stops the SSD from being overwritten every 1.5 seconds)
    bool layoutChanged = (g_openApps.size() != g_lastAppCount);
    g_lastAppCount = g_openApps.size();

    char* userProfile;
    size_t len;
    _dupenv_s(&userProfile, &len, "USERPROFILE");
    if (!userProfile) return;

    std::string baseDir = std::string(userProfile) + "\\Documents";
    std::string iconDir = baseDir + "\\RadarIcons";
    CreateDirectoryA(iconDir.c_str(), NULL);

    std::string json = "[";
    for (size_t i = 0; i < g_openApps.size(); ++i) {
        HWND currentHwnd = g_openApps[i].hwnd;
        std::string iconPath = iconDir + "\\" + std::to_string((uintptr_t)currentHwnd) + ".png";

        // OPTIMIZATION 2: Only encode and save the PNG if we have NEVER seen this window before!
        if (g_cachedIcons.find(currentHwnd) == g_cachedIcons.end()) {
            SaveIconAsPng(currentHwnd, iconDir);
            g_cachedIcons.insert(currentHwnd); // Remember it so we never encode it again
            layoutChanged = true; // Force a JSON update so Flutter knows about the new icon
        }

        for (auto& c : iconPath) if (c == '\\') c = '/';

        std::wstring wtitle = g_openApps[i].title;
        int size = WideCharToMultiByte(CP_UTF8, 0, wtitle.c_str(), -1, NULL, 0, NULL, NULL);
        std::string title(size, 0);
        WideCharToMultiByte(CP_UTF8, 0, wtitle.c_str(), -1, &title[0], size, NULL, NULL);
        title.pop_back();

        json += "{\"id\": " + std::to_string((uintptr_t)currentHwnd) +
            ", \"title\": \"" + title +
            "\", \"iconPath\": \"" + iconPath + "\"}";

        if (i < g_openApps.size() - 1) json += ",";
    }
    json += "]";

    // Add the fullscreen state as a master wrapper around your apps array
    bool isFs = IsForegroundFullscreen();
    std::string finalJson = "{ \"isFullscreen\": " + std::string(isFs ? "true" : "false") +
        ", \"apps\": " + json + " }";

    // OPTIMIZATION 3: Only write to the physical SSD if the data actually changed!
    if (layoutChanged || finalJson != g_lastJson) {
        std::string path = baseDir + "\\radar_apps.json";
        std::ofstream outFile(path);
        outFile << finalJson; // Write the new wrapped JSON
        outFile.close();
        g_lastJson = finalJson;
    }

    free(userProfile);
}

// --- THE IPC NAMED PIPE SERVER (BACKGROUND THREAD) ---
void PipeServerThread() {
    while (true) {
        // 1. Create the Named Pipe tunnel in Windows RAM
        HANDLE hPipe = CreateNamedPipeW(
            L"\\\\.\\pipe\\WallpaperEnginePipe",
            PIPE_ACCESS_DUPLEX,
            PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT,
            PIPE_UNLIMITED_INSTANCES,
            1024, 1024, 0, NULL);

        if (hPipe == INVALID_HANDLE_VALUE) continue;

        // 2. Wait indefinitely for Flutter to connect
        if (ConnectNamedPipe(hPipe, NULL) != FALSE || GetLastError() == ERROR_PIPE_CONNECTED) {
            char buffer[1024];
            DWORD bytesRead;

            // 3. Read the message Flutter sends down the pipe
            if (ReadFile(hPipe, buffer, sizeof(buffer) - 1, &bytesRead, NULL)) {
                buffer[bytesRead] = '\0';
                std::string message(buffer);

                // 4. Parse the command!
                if (message == "PAUSE" && g_player != nullptr) {
                    g_isManuallyPaused = true; // ENGAGE THE OVERRIDE LOCK
                    g_player->Pause();
                }
                else if (message == "PLAY" && g_player != nullptr) {
                    g_isManuallyPaused = false; // RELEASE THE OVERRIDE LOCK
                    g_player->Play();
                    g_isPaused = false; // Reset the auto-state
                }
                // --- CUSTOM DOCK COMMANDS ---
                else if (message == "DOCK|ENABLE") {
                    ToggleNativeTaskbar(false); // Hide the Windows one!
                }
                else if (message == "DOCK|DISABLE") {
                    ToggleNativeTaskbar(true);  // Bring it back!
                }
                else if (message.rfind("CHANGE|", 0) == 0 && g_player != nullptr) {
                    // Extract the file path
                    std::string path = message.substr(7);

                    // Translate standard UTF-8 text into Windows Wide-Text (UTF-16)
                    int size_needed = MultiByteToWideChar(CP_UTF8, 0, &path[0], (int)path.size(), NULL, 0);
                    std::wstring wPath(size_needed, 0);
                    MultiByteToWideChar(CP_UTF8, 0, &path[0], (int)path.size(), &wPath[0], size_needed);

                    // Swap the video!
                    g_player->Source(MediaSource::CreateFromUri(Uri(wPath)));
                    g_player->Play();
                }
                
                else if (message.rfind("FOCUS|", 0) == 0) {
                    // 1. Extract the Window ID from the pipe message
                    std::string idStr = message.substr(6);
                    HWND targetHwnd = (HWND)(uintptr_t)std::stoull(idStr);

                    if (targetHwnd && IsWindow(targetHwnd)) {

                        // 2. If the window is minimized to the taskbar, restore it!
                        if (IsIconic(targetHwnd)) {
                            ShowWindow(targetHwnd, SW_RESTORE);
                        }

                        // 3. THE "CHEAT CODE" (Thread Input Attachment)
                        HWND hForeground = GetForegroundWindow();
                        DWORD idForeground = GetWindowThreadProcessId(hForeground, NULL);
                        DWORD idTarget = GetWindowThreadProcessId(targetHwnd, NULL);
                        DWORD idMyThread = GetCurrentThreadId();

                        // If the app isn't already in focus, force it!
                        if (idForeground != idTarget) {
                            // Briefly merge our thread with the currently focused thread
                            AttachThreadInput(idForeground, idMyThread, TRUE);

                            // Now Windows trusts us! Pull the app to the front.
                            SetForegroundWindow(targetHwnd);
                            BringWindowToTop(targetHwnd);

                            // Immediately detach so we don't crash the OS message pump
                            AttachThreadInput(idForeground, idMyThread, FALSE);
                        }
                        else {
                            // Fallback for simple cases
                            SetForegroundWindow(targetHwnd);
                        }
                    }
                }

                else if (message == "MORPH|TASKBAR") {
                    HWND hwnd = FindWindowW(NULL, L"wallpaper_ui");
                    if (hwnd) {
                        // 1. Rip off the borders
                        LONG_PTR style = GetWindowLongPtr(hwnd, GWL_STYLE);
                        style &= ~(WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_SYSMENU);
                        SetWindowLongPtr(hwnd, GWL_STYLE, style);

                        // 2. Add Layered ExStyle for Transparency
                        LONG_PTR exStyle = GetWindowLongPtr(hwnd, GWL_EXSTYLE);
                        SetWindowLongPtr(hwnd, GWL_EXSTYLE, exStyle | WS_EX_LAYERED);

                        // 3. Calculate Bottom-Center coordinates
                        int screenW = GetSystemMetrics(SM_CXSCREEN);
                        int screenH = GetSystemMetrics(SM_CYSCREEN);
                        int dockW = 800;
                        int dockH = 100;
                        int posX = (screenW - dockW) / 2;
                        int posY = screenH - dockH - 20;

                        // 4. Teleport, Resize, and force Always-On-Top
                        SetWindowPos(hwnd, HWND_TOPMOST, posX, posY, dockW, dockH, SWP_FRAMECHANGED | SWP_SHOWWINDOW);

                        // 5. Apply the Glass Effect
                        SetWindowGlass(hwnd, true);
                    }
                }
                else if (message == "MORPH|GALLERY") {
                    HWND hwnd = FindWindowW(NULL, L"wallpaper_ui");
                    if (hwnd) {
                        // 1. Restore the borders and title bar
                        LONG_PTR style = GetWindowLongPtr(hwnd, GWL_STYLE);
                        style |= (WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_SYSMENU);
                        SetWindowLongPtr(hwnd, GWL_STYLE, style);

                        // 2. Calculate Center-Screen coordinates
                        int screenW = GetSystemMetrics(SM_CXSCREEN);
                        int screenH = GetSystemMetrics(SM_CYSCREEN);
                        int galW = 800;
                        int galH = 600;
                        int posX = (screenW - galW) / 2;
                        int posY = (screenH - galH) / 2;

                        // 3. Teleport, Resize, and REMOVE Always-On-Top
                        SetWindowPos(hwnd, HWND_NOTOPMOST, posX, posY, galW, galH, SWP_FRAMECHANGED | SWP_SHOWWINDOW);

                        // 4. Remove the Glass Effect
                        SetWindowGlass(hwnd, false);
                    }
                }
                else if (message == "SYS|START_MENU") {
                    // Simulates pressing the physical "Windows" key to open the Start Menu
                    keybd_event(VK_LWIN, 0, 0, 0);
                    keybd_event(VK_LWIN, 0, KEYEVENTF_KEYUP, 0);
                    }
                else if (message == "SYS|ACTION_CENTER") {
                    // Simulates "Win + A" to open the Windows 11 Wi-Fi/Bluetooth/Audio panel
                    keybd_event(VK_LWIN, 0, 0, 0);
                    keybd_event('A', 0, 0, 0);
                    keybd_event('A', 0, KEYEVENTF_KEYUP, 0);
                    keybd_event(VK_LWIN, 0, KEYEVENTF_KEYUP, 0);
                    }
                else if (message == "GET_APPS") {
                    // Triggers the OS scan and dumps the JSON file
                    ScanAppsAndSaveJson();
                }
            }
        }

        // 5. Close the connection and loop back to listen for the next command
        DisconnectNamedPipe(hPipe);
        CloseHandle(hPipe);
    }
}

// --- READ SAVED WALLPAPER CONFIG ---
std::wstring GetSavedWallpaperPath() {
    // 1. Find the Documents folder
    char* userProfile;
    size_t len;
    _dupenv_s(&userProfile, &len, "USERPROFILE");
    if (!userProfile) return L"file:///C:/Users/maala/Downloads/wallpapers/batman.mp4"; // Default fallback!

    std::string configPath = std::string(userProfile) + "\\Documents\\engine_config.txt";
    free(userProfile);

    // 2. Open the text file and read the path
    std::ifstream configFile(configPath);
    if (configFile.is_open()) {
        std::string savedPath;
        std::getline(configFile, savedPath);
        configFile.close();

        if (!savedPath.empty()) {
            // Translate the string to Windows Wide-Text (UTF-16)
            int size_needed = MultiByteToWideChar(CP_UTF8, 0, &savedPath[0], (int)savedPath.size(), NULL, 0);
            std::wstring wPath(size_needed, 0);
            MultiByteToWideChar(CP_UTF8, 0, &savedPath[0], (int)savedPath.size(), &wPath[0], size_needed);

            return L"file:///" + wPath;
        }
    }

    // 3. If no file exists, return your default Yuta wallpaper
    return L"file:///C:/Users/maala/Downloads/wallpapers/batman.mp4";
}

int WINAPI WinMain(_In_ HINSTANCE hInstance, _In_opt_ HINSTANCE hPrevInstance, _In_ LPSTR lpCmdLine, _In_ int nCmdShow) {
    try {
        // 1. Force raw physical pixels (DPI Bypass)
        HMODULE hUser32 = LoadLibraryW(L"user32.dll");
        if (hUser32) {
            typedef BOOL(WINAPI* SetProcessDpiAwarenessContextProc)(DPI_AWARENESS_CONTEXT);
            auto setDpiCtx = (SetProcessDpiAwarenessContextProc)GetProcAddress(hUser32, "SetProcessDpiAwarenessContext");
            if (setDpiCtx) setDpiCtx(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
            else SetProcessDPIAware();
        }
        else {
            SetProcessDPIAware();
        }

        GdiplusStartupInput gdiplusStartupInput;
        GdiplusStartup(&gdiplusToken, &gdiplusStartupInput, NULL);

        init_apartment(apartment_type::single_threaded);

        DispatcherQueueOptions options{ sizeof(DispatcherQueueOptions), DQTYPE_THREAD_CURRENT, DQTAT_COM_NONE };
        ABI::Windows::System::IDispatcherQueueController* controller = nullptr;
        CreateDispatcherQueueController(options, &controller);

        WNDCLASSEXW wc = { sizeof(wc) };
        wc.lpfnWndProc = WindowProc;
        wc.hInstance = hInstance;
        wc.lpszClassName = L"ModernVideoWallpaperClass";
        RegisterClassExW(&wc);

        int screenWidth = GetSystemMetrics(SM_CXSCREEN);
        int screenHeight = GetSystemMetrics(SM_CYSCREEN);

        // 2. Wake up the Desktop Canvas
        HWND progman = FindWindowW(L"Progman", L"Program Manager");
        SendMessageTimeoutW(progman, 0x052C, 0, 0, SMTO_NORMAL, 1000, nullptr);

        HWND shellView = FindWindowExW(progman, NULL, L"SHELLDLL_DefView", NULL);
        HWND workerW = FindWindowExW(progman, NULL, L"WorkerW", NULL);

        if (shellView == nullptr) {
            MessageBoxW(NULL, L"Could not find SHELLDLL_DefView!", L"Error", MB_ICONERROR);
            return -1;
        }

        // 3. Create the Pure Hardware Portal
        HWND myWindow = CreateWindowExW(
            WS_EX_NOREDIRECTIONBITMAP, L"ModernVideoWallpaperClass", L"Video Engine",
            WS_POPUP | WS_VISIBLE | WS_CLIPSIBLINGS,
            0, 0, screenWidth, screenHeight,
            nullptr, nullptr, hInstance, nullptr
        );

        Compositor compositor;
        auto interop = compositor.as<ABI::Windows::UI::Composition::Desktop::ICompositorDesktopInterop>();
        winrt::Windows::UI::Composition::Desktop::DesktopWindowTarget target{ nullptr };
        interop->CreateDesktopWindowTarget(myWindow, true, reinterpret_cast<ABI::Windows::UI::Composition::Desktop::IDesktopWindowTarget**>(put_abi(target)));

        MediaPlayer player;
        player.AutoPlay(false);
        player.IsLoopingEnabled(true);
        player.CommandManager().IsEnabled(false);
        player.IsVideoFrameServerEnabled(false); // FORCES HARDWARE ACCELERATION DIRECT TO DWM

        // Replace it with our new persistence reader:
        std::wstring savedUriString = GetSavedWallpaperPath();
        Uri videoUri(savedUriString);
        player.Source(MediaSource::CreateFromUri(videoUri));

        // --- THE FINAL BOSS FIX ---
        // Force the hardware decoder to render at native 1080p instead of the 640x480 default!
        player.SetSurfaceSize({ (float)screenWidth, (float)screenHeight });

        auto surface = player.GetSurface(compositor);
        auto brush = compositor.CreateSurfaceBrush(surface.CompositionSurface());
        brush.Stretch(CompositionStretch::UniformToFill);

        auto visual = compositor.CreateSpriteVisual();
        visual.Brush(brush);
        visual.Size({ (float)screenWidth, (float)screenHeight });

        target.Root(visual);
        player.Play();

        g_player = &player;

        // --- START THE BACKGROUND THREADS ---
        std::thread(PipeServerThread).detach();
        std::thread(StartRadarThread).detach(); // <--- ADD THIS EXACT LINE!

        // (Your SetTimer and SetParent code goes here...)

        // Create a Heartbeat that checks the screen every 500 milliseconds
        SetTimer(NULL, 1, 500, (TIMERPROC)ResourceMonitorTimer);

        // 4. The Z-Order Injection (SetParent, SetWindowPos, etc...)

        // --- ACTIVATE SMART RESOURCE MONITOR ---
        g_player = &player; // Give the global pointer access to our video player

   
        // 4. The Z-Order Injection
        SetWindowLongW(myWindow, GWL_STYLE, WS_CHILD | WS_VISIBLE | WS_CLIPSIBLINGS | WS_CLIPCHILDREN);
        SetParent(myWindow, progman);
        SetWindowPos(myWindow, shellView, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);
        if (workerW != nullptr) {
            SetWindowPos(workerW, myWindow, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        }

        MSG msg;
        while (GetMessage(&msg, nullptr, 0, 0)) {
            TranslateMessage(&msg);
            DispatchMessage(&msg);
        }

        GdiplusShutdown(gdiplusToken);
    }
    catch (winrt::hresult_error const& ex) {
        MessageBoxW(NULL, ex.message().c_str(), L"FATAL WINRT CRASH", MB_ICONERROR);
        return -1;
    }

    // --- CLEANUP BEFORE EXIT ---
    ToggleNativeTaskbar(true); // Always restore the taskbar when closing!

    return 0;
}