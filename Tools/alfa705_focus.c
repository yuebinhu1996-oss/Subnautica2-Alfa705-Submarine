
/* Win64 Lua C ABI. Return the caller's true sentinel already on the
 * Lua argument stack, or return no values. No host Lua symbols are imported. */
typedef void *HWND;
typedef unsigned long DWORD;
__declspec(dllimport) HWND __stdcall GetForegroundWindow(void);
__declspec(dllimport) DWORD __stdcall GetWindowThreadProcessId(HWND, DWORD *);
__declspec(dllimport) DWORD __stdcall GetCurrentProcessId(void);
__declspec(dllimport) int __stdcall GetClassNameW(HWND, unsigned short *, int);
__declspec(dllimport) int __stdcall IsWindowVisible(HWND);
__declspec(dllimport) int __stdcall IsIconic(HWND);
__declspec(dllimport) short __stdcall GetAsyncKeyState(int);

static int is_game_foreground(void)
{
    static const unsigned short unreal_window[] = {
        'U','n','r','e','a','l','W','i','n','d','o','w',0
    };
    unsigned short window_class[32];
    DWORD owner = 0;
    HWND foreground = GetForegroundWindow();
    if (!foreground || !GetWindowThreadProcessId(foreground, &owner) ||
        owner != GetCurrentProcessId() || !IsWindowVisible(foreground) || IsIconic(foreground))
        return 0;

    int size = GetClassNameW(foreground, window_class, 32);
    if (size != (int)(sizeof unreal_window / sizeof *unreal_window) - 1)
        return 0;
    for (int i = 0; i < size; ++i)
        if (window_class[i] != unreal_window[i])
            return 0;

    return GetForegroundWindow() == foreground;
}

__declspec(dllexport) int alfa705_is_foreground(void *lua_state)
{
    (void)lua_state;
    return is_game_foreground();
}

/* Only called in the focus-rearm path with the Lua arguments false, true.
 * One returned value is true, two values begin with false, zero is unreadable.
 * Do not use the Windows low bit (recent key press), which is shared. */
static int physical_motion_down(int key)
{
    return ((unsigned short)GetAsyncKeyState(key) & 0x8000U) != 0;
}

#define MOTION_KEY(name, key) \
    __declspec(dllexport) int alfa705_helm_##name(void *lua_state) \
    { \
        (void)lua_state; \
        if (!is_game_foreground()) return 0; \
        const int down = physical_motion_down(key); \
        if (!is_game_foreground()) return 0; \
        return down ? 1 : 2; \
    }

MOTION_KEY(W, 'W')
MOTION_KEY(S, 'S')
MOTION_KEY(D, 'D')
MOTION_KEY(A, 'A')
MOTION_KEY(E, 'E')
MOTION_KEY(Q, 'Q')
MOTION_KEY(SpaceBar, 0x20)
MOTION_KEY(C, 'C')

__declspec(dllexport) int alfa705_helm_neutral(void *lua_state)
{
    (void)lua_state;
    if (!is_game_foreground()) return 0;
    const int neutral = !(physical_motion_down('W') || physical_motion_down('S') ||
        physical_motion_down('D') || physical_motion_down('A') ||
        physical_motion_down('E') || physical_motion_down('Q') ||
        physical_motion_down(0x20) || physical_motion_down('C'));
    if (!is_game_foreground()) return 0;
    return neutral ? 1 : 2;
}
