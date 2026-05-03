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
    case WM_DESTROY:
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(hwnd, uMsg, wParam, lParam);
}

int WINAPI WinMain(HINSTANCE hInstance, HINSTANCE hPrevInstance, LPSTR lpCmdLine, int nCmdShow) {
    try {
        // 0. THE DPI OVERRIDE (Fixes the 2/3 screen and low quality video!)
        // This forces Windows to give us raw 1080p pixels instead of scaled "zoomed" pixels.
        HMODULE hUser32 = LoadLibraryW(L"user32.dll");
        typedef BOOL(WINAPI* SetProcessDpiAwarenessContextProc)(DPI_AWARENESS_CONTEXT);
        SetProcessDpiAwarenessContextProc setDpiCtx = (SetProcessDpiAwarenessContextProc)GetProcAddress(hUser32, "SetProcessDpiAwarenessContext");
        if (setDpiCtx) setDpiCtx(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        else SetProcessDPIAware();

        init_apartment(apartment_type::single_threaded);

        DispatcherQueueOptions options{ sizeof(DispatcherQueueOptions), DQTYPE_THREAD_CURRENT, DQTAT_COM_NONE };
        ABI::Windows::System::IDispatcherQueueController* controller = nullptr;
        CreateDispatcherQueueController(options, &controller);

        WNDCLASSEXW wc = { sizeof(wc) };
        wc.lpfnWndProc = WindowProc;
        wc.hInstance = hInstance;
        wc.lpszClassName = L"ModernVideoWallpaperClass";
        RegisterClassExW(&wc);

        // Because of Step 0, these variables will now hold your TRUE physical resolution (e.g. 1920 and 1080)
        int screenWidth = GetSystemMetrics(SM_CXSCREEN);
        int screenHeight = GetSystemMetrics(SM_CYSCREEN);

        HWND progman = FindWindowW(L"Progman", L"Program Manager");
        SendMessageTimeoutW(progman, 0x052C, 0, 0, SMTO_NORMAL, 1000, nullptr);

        HWND shellView = FindWindowExW(progman, NULL, L"SHELLDLL_DefView", NULL);
        HWND workerW = FindWindowExW(progman, NULL, L"WorkerW", NULL);

        if (shellView == nullptr) {
            MessageBoxW(NULL, L"Could not find SHELLDLL_DefView!", L"Error", MB_ICONERROR);
            return -1;
        }

        HWND myWindow = CreateWindowExW(
            WS_EX_LAYERED, L"ModernVideoWallpaperClass", L"Video Engine",
            WS_POPUP | WS_VISIBLE | WS_CLIPSIBLINGS,
            0, 0, screenWidth, screenHeight,
            nullptr, nullptr, hInstance, nullptr
        );

        SetLayeredWindowAttributes(myWindow, 0, 255, LWA_ALPHA);

        Compositor compositor;
        auto interop = compositor.as<ABI::Windows::UI::Composition::Desktop::ICompositorDesktopInterop>();
        winrt::Windows::UI::Composition::Desktop::DesktopWindowTarget target{ nullptr };

        check_hresult(interop->CreateDesktopWindowTarget(myWindow, true, reinterpret_cast<ABI::Windows::UI::Composition::Desktop::IDesktopWindowTarget**>(put_abi(target))));

        MediaPlayer player;
        player.IsLoopingEnabled(true);

        Uri videoUri(L"file:///C:/Users/maala/Downloads/vegeta.mp4");
        player.Source(MediaSource::CreateFromUri(videoUri));

        auto surface = player.GetSurface(compositor);
        auto brush = compositor.CreateSurfaceBrush(surface.CompositionSurface());
        brush.Stretch(CompositionStretch::UniformToFill);

        auto visual = compositor.CreateSpriteVisual();
        visual.Brush(brush);
        visual.Size({ (float)screenWidth, (float)screenHeight });

        target.Root(visual);
        player.Play();

        SetParent(myWindow, progman);
        SetWindowLongW(myWindow, GWL_STYLE, WS_CHILD | WS_VISIBLE | WS_CLIPSIBLINGS);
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