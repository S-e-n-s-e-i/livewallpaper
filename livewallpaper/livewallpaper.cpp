#include <windows.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.System.h>
#include <winrt/Windows.UI.Composition.h>
#include <winrt/Windows.UI.Composition.Desktop.h>
#include <winrt/Windows.Media.Core.h>
#include <winrt/Windows.Media.Playback.h>
#include <windows.ui.composition.interop.h>
#include <DispatcherQueue.h>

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
        player.IsLoopingEnabled(true);
        player.CommandManager().IsEnabled(false);

        // Put your glorious 1080p Batman file back in!
        Uri videoUri(L"file:///C:/Users/maala/Downloads/batman.mp4");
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
    }
    catch (winrt::hresult_error const& ex) {
        MessageBoxW(NULL, ex.message().c_str(), L"FATAL WINRT CRASH", MB_ICONERROR);
        return -1;
    }

    return 0;
}