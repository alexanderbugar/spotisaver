#define UNICODE
#define _UNICODE
#define WIN32_LEAN_AND_MEAN

#include <windows.h>
#include <objidl.h>
#include <gdiplus.h>
#include <shlobj.h>
#include <algorithm>
#include <cmath>
#include <cwctype>
#include <cstdlib>
#include <ctime>
#include <memory>
#include <string>
#include <vector>

#pragma comment(lib, "user32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "gdiplus.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "ole32.lib")

namespace
{
    bool FileExistsW(const std::wstring& path)
    {
        DWORD attr = GetFileAttributesW(path.c_str());
        return attr != INVALID_FILE_ATTRIBUTES && (attr & FILE_ATTRIBUTE_DIRECTORY) == 0;
    }

    std::wstring ReadRegistryString(HKEY root, const wchar_t* subKey, const wchar_t* valueName)
    {
        HKEY key = nullptr;
        if (RegOpenKeyExW(root, subKey, 0, KEY_READ, &key) != ERROR_SUCCESS)
            return L"";

        DWORD type = 0;
        DWORD size = 0;
        std::wstring result;
        if (RegQueryValueExW(key, valueName, nullptr, &type, nullptr, &size) == ERROR_SUCCESS &&
            (type == REG_SZ || type == REG_EXPAND_SZ) && size >= sizeof(wchar_t))
        {
            result.resize(size / sizeof(wchar_t));
            if (RegQueryValueExW(key, valueName, nullptr, &type, reinterpret_cast<LPBYTE>(result.data()), &size) == ERROR_SUCCESS)
            {
                while (!result.empty() && result.back() == L'\0')
                    result.pop_back();
            }
            else
            {
                result.clear();
            }
        }
        RegCloseKey(key);
        return result;
    }

    std::wstring GetKnownFolderPathW(REFKNOWNFOLDERID id)
    {
        PWSTR raw = nullptr;
        if (FAILED(SHGetKnownFolderPath(id, 0, nullptr, &raw)) || raw == nullptr)
            return L"";
        std::wstring path(raw);
        CoTaskMemFree(raw);
        return path;
    }

    std::wstring FindSpotiSaverExe()
    {
        // 1. Sibling SpotiSaver.exe next to SpotiSaver.scr
        wchar_t modulePath[MAX_PATH] = {};
        if (GetModuleFileNameW(nullptr, modulePath, MAX_PATH) > 0)
        {
            std::wstring dir(modulePath);
            size_t slash = dir.find_last_of(L"\\/");
            if (slash != std::wstring::npos)
            {
                std::wstring sibling = dir.substr(0, slash + 1) + L"SpotiSaver.exe";
                if (FileExistsW(sibling))
                    return sibling;
            }
        }

        // 2. Recorded by SpotiSaver.exe on launch / install
        std::wstring fromReg = ReadRegistryString(HKEY_CURRENT_USER, L"Software\\SpotiSaver", L"AppExePath");
        if (!fromReg.empty() && FileExistsW(fromReg))
            return fromReg;

        // 3. Per-user AppData install location
        std::wstring localAppData = GetKnownFolderPathW(FOLDERID_LocalAppData);
        if (!localAppData.empty())
        {
            std::wstring candidate1 = localAppData + L"\\SpotiSaver\\App\\SpotiSaver.exe";
            if (FileExistsW(candidate1))
                return candidate1;

            std::wstring candidate2 = localAppData + L"\\SpotiSaver\\SpotiSaver.exe";
            if (FileExistsW(candidate2))
                return candidate2;
        }

        // 4. Program Files install location
        std::wstring programFiles = GetKnownFolderPathW(FOLDERID_ProgramFiles);
        if (!programFiles.empty())
        {
            std::wstring candidate = programFiles + L"\\SpotiSaver\\SpotiSaver.exe";
            if (FileExistsW(candidate))
                return candidate;
        }

        return L"";
    }

    int LaunchAndOptionallyWait(const std::wstring& exePath, const std::wstring& args, bool waitForExit)
    {
        if (exePath.empty())
            return 1;

        std::wstring cmdLine = L"\"" + exePath + L"\" " + args;
        std::vector<wchar_t> mutableCmd(cmdLine.begin(), cmdLine.end());
        mutableCmd.push_back(L'\0');

        std::wstring workDir = exePath;
        size_t slash = workDir.find_last_of(L"\\/");
        if (slash != std::wstring::npos)
            workDir.resize(slash);

        STARTUPINFOW si{};
        si.cb = sizeof(si);
        PROCESS_INFORMATION pi{};

        BOOL ok = CreateProcessW(
            exePath.c_str(),
            mutableCmd.data(),
            nullptr,
            nullptr,
            FALSE,
            0,
            nullptr,
            workDir.empty() ? nullptr : workDir.c_str(),
            &si,
            &pi);

        if (!ok)
            return 1;

        if (waitForExit)
            WaitForSingleObject(pi.hProcess, INFINITE);

        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
        return 0;
    }

    // ---- Lightweight GDI+ Preview Renderer for `/p <HWND>` inside Windows desk.cpl ----

    struct PreviewState
    {
        HWND parentHwnd = nullptr;
        std::vector<std::unique_ptr<Gdiplus::Image>> images;
        std::vector<int> tileIndices;
        int cols = 4;
        int rows = 3;
    };

    const Gdiplus::Color kFallbackColors[16] = {
        Gdiplus::Color(255, 224, 72, 92),  Gdiplus::Color(255, 32, 138, 226),
        Gdiplus::Color(255, 38, 178, 108), Gdiplus::Color(255, 238, 146, 46),
        Gdiplus::Color(255, 142, 82, 234), Gdiplus::Color(255, 58, 68, 86),
        Gdiplus::Color(255, 214, 62, 138), Gdiplus::Color(255, 36, 166, 170),
        Gdiplus::Color(255, 206, 160, 82), Gdiplus::Color(255, 86, 102, 230),
        Gdiplus::Color(255, 226, 96, 60),  Gdiplus::Color(255, 118, 182, 72),
        Gdiplus::Color(255, 56, 128, 184), Gdiplus::Color(255, 194, 60, 76),
        Gdiplus::Color(255, 98, 66, 148),  Gdiplus::Color(255, 66, 158, 138)
    };

    void LoadCachedPreviewImages(PreviewState& state)
    {
        std::wstring localAppData = GetKnownFolderPathW(FOLDERID_LocalAppData);
        if (localAppData.empty())
            return;

        std::wstring cacheDir = localAppData + L"\\SpotiSaver\\ArtworkCache\\";
        WIN32_FIND_DATAW fd{};
        HANDLE hFind = FindFirstFileW((cacheDir + L"*.jpg").c_str(), &fd);
        if (hFind == INVALID_HANDLE_VALUE)
            return;

        do
        {
            if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0)
                continue;

            auto img = std::make_unique<Gdiplus::Image>((cacheDir + fd.cFileName).c_str());
            if (img && img->GetLastStatus() == Gdiplus::Ok)
                state.images.push_back(std::move(img));

            if (state.images.size() >= 24)
                break;
        } while (FindNextFileW(hFind, &fd));

        FindClose(hFind);
    }

    void AddRoundedRectPath(Gdiplus::GraphicsPath& path, float x, float y, float w, float h, float r)
    {
        float d = r * 2.0f;
        if (d < 1.0f)
        {
            path.AddRectangle(Gdiplus::RectF(x, y, w, h));
            return;
        }
        path.AddArc(x, y, d, d, 180.0f, 90.0f);
        path.AddArc(x + w - d, y, d, d, 270.0f, 90.0f);
        path.AddArc(x + w - d, y + h - d, d, d, 0.0f, 90.0f);
        path.AddArc(x, y + h - d, d, d, 90.0f, 90.0f);
        path.CloseFigure();
    }

    void PaintPreview(HWND hwnd, PreviewState* state)
    {
        PAINTSTRUCT ps{};
        HDC hdc = BeginPaint(hwnd, &ps);
        RECT rc{};
        GetClientRect(hwnd, &rc);
        int width = rc.right - rc.left;
        int height = rc.bottom - rc.top;

        if (width > 0 && height > 0 && state != nullptr)
        {
            Gdiplus::Bitmap backBuffer(width, height, PixelFormat32bppARGB);
            Gdiplus::Graphics g(&backBuffer);
            g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
            g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);

            // Obsidian backdrop (no notch veil, no clock veil, no shadow)
            g.Clear(Gdiplus::Color(255, 11, 11, 14));

            float gap = 3.0f;
            float tileSize = (static_cast<float>(height) - gap * (state->rows + 1)) / static_cast<float>(state->rows);
            if (tileSize > 4.0f)
            {
                float stride = tileSize + gap;
                int cols = (std::max)(2, static_cast<int>(ceilf((width - gap) / stride)));
                float totalW = cols * tileSize + (cols - 1) * gap;
                float totalH = state->rows * tileSize + (state->rows - 1) * gap;
                float ox = (width - totalW) * 0.5f;
                float oy = (height - totalH) * 0.5f;
                float radius = tileSize * 0.16f;

                int needed = cols * state->rows;
                int pool = state->images.empty() ? 16 : static_cast<int>(state->images.size());
                if (static_cast<int>(state->tileIndices.size()) != needed)
                {
                    state->cols = cols;
                    state->tileIndices.resize(needed);
                    for (int i = 0; i < needed; ++i)
                        state->tileIndices[i] = i % pool;
                }

                Gdiplus::Pen rimPen(Gdiplus::Color(32, 255, 255, 255), 0.75f);

                for (int idx = 0; idx < needed; ++idx)
                {
                    int r = idx / cols;
                    int c = idx % cols;
                    float x = ox + c * stride;
                    float y = oy + r * stride;

                    Gdiplus::GraphicsPath clipPath;
                    AddRoundedRectPath(clipPath, x, y, tileSize, tileSize, radius);

                    Gdiplus::GraphicsState saved = g.Save();
                    g.SetClip(&clipPath);

                    int itemIdx = state->tileIndices[idx] % pool;
                    if (!state->images.empty())
                    {
                        g.DrawImage(state->images[itemIdx].get(), x, y, tileSize, tileSize);
                    }
                    else
                    {
                        Gdiplus::SolidBrush brush(kFallbackColors[itemIdx % 16]);
                        g.FillRectangle(&brush, x, y, tileSize, tileSize);
                    }

                    g.Restore(saved);
                    g.DrawPath(&rimPen, &clipPath);
                }
            }

            Gdiplus::Graphics screenG(hdc);
            screenG.DrawImage(&backBuffer, 0, 0);
        }

        EndPaint(hwnd, &ps);
    }

    LRESULT CALLBACK PreviewWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam)
    {
        auto* state = reinterpret_cast<PreviewState*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
        switch (msg)
        {
        case WM_CREATE:
        {
            auto* cs = reinterpret_cast<CREATESTRUCTW*>(lParam);
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
            SetTimer(hwnd, 1, 3000, nullptr);
            return 0;
        }
        case WM_TIMER:
            if (state != nullptr)
            {
                if (!IsWindow(state->parentHwnd))
                {
                    PostQuitMessage(0);
                    return 0;
                }
                int pool = state->images.empty() ? 16 : static_cast<int>(state->images.size());
                if (!state->tileIndices.empty() && pool > 1)
                {
                    int slot = std::rand() % static_cast<int>(state->tileIndices.size());
                    state->tileIndices[slot] = std::rand() % pool;
                    InvalidateRect(hwnd, nullptr, FALSE);
                }
            }
            return 0;
        case WM_PAINT:
            PaintPreview(hwnd, state);
            return 0;
        case WM_ERASEBKGND:
            return 1;
        case WM_DESTROY:
            KillTimer(hwnd, 1);
            PostQuitMessage(0);
            return 0;
        default:
            return DefWindowProcW(hwnd, msg, wParam, lParam);
        }
    }

    int RunDeskCplPreview(HINSTANCE hInstance, HWND parentHwnd)
    {
        if (!IsWindow(parentHwnd))
            return 0;

        std::srand(static_cast<unsigned int>(std::time(nullptr)));

        Gdiplus::GdiplusStartupInput gdiInput{};
        ULONG_PTR gdiToken = 0;
        if (Gdiplus::GdiplusStartup(&gdiToken, &gdiInput, nullptr) != Gdiplus::Ok)
            return 1;

        PreviewState state;
        state.parentHwnd = parentHwnd;
        LoadCachedPreviewImages(state);

        WNDCLASSW wc{};
        wc.lpfnWndProc = PreviewWndProc;
        wc.hInstance = hInstance;
        wc.lpszClassName = L"SpotiSaverPreviewStubClass";
        RegisterClassW(&wc);

        RECT rc{};
        GetClientRect(parentHwnd, &rc);

        HWND child = CreateWindowExW(
            0,
            wc.lpszClassName,
            L"SpotiSaver",
            WS_CHILD | WS_VISIBLE | WS_CLIPCHILDREN,
            0, 0,
            rc.right - rc.left,
            rc.bottom - rc.top,
            parentHwnd,
            nullptr,
            hInstance,
            &state);

        if (child != nullptr)
        {
            MSG msg{};
            while (GetMessageW(&msg, nullptr, 0, 0) > 0)
            {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        }

        state.images.clear();
        Gdiplus::GdiplusShutdown(gdiToken);
        return 0;
    }
}

int WINAPI wWinMain(HINSTANCE hInstance, HINSTANCE, PWSTR lpCmdLine, int)
{
    int argc = 0;
    LPWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);

    wchar_t mode = L'c'; // Default to settings if launched directly with no args
    HWND previewParent = nullptr;

    if (argv != nullptr && argc > 1)
    {
        std::wstring arg1(argv[1]);
        if (arg1.size() >= 2 && (arg1[0] == L'/' || arg1[0] == L'-'))
        {
            mode = static_cast<wchar_t>(std::towlower(arg1[1]));
            if (mode == L'p')
            {
                std::wstring hwndText;
                if (arg1.size() > 2)
                {
                    hwndText = arg1.substr(2);
                    if (!hwndText.empty() && hwndText[0] == L':')
                        hwndText.erase(0, 1);
                }
                else if (argc > 2)
                {
                    hwndText = argv[2];
                }
                if (!hwndText.empty())
                {
                    unsigned long long raw = std::wcstoull(hwndText.c_str(), nullptr, 10);
                    previewParent = reinterpret_cast<HWND>(static_cast<uintptr_t>(raw));
                }
            }
        }
    }

    if (argv != nullptr)
        LocalFree(argv);

    if (mode == L'p' && previewParent != nullptr)
        return RunDeskCplPreview(hInstance, previewParent);

    std::wstring exePath = FindSpotiSaverExe();
    if (exePath.empty())
    {
        if (mode == L'c')
        {
            MessageBoxW(
                nullptr,
                L"SpotiSaver.exe could not be found. Launch SpotiSaver once or re-run scripts\\install-screensaver.ps1.",
                L"SpotiSaver",
                MB_OK | MB_ICONWARNING);
        }
        return 1;
    }

    if (mode == L's')
        return LaunchAndOptionallyWait(exePath, L"--screensaver", /*waitForExit=*/true);

    return LaunchAndOptionallyWait(exePath, L"--settings", /*waitForExit=*/false);
}
