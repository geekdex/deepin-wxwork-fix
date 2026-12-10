#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <string.h>
#include <wchar.h>

typedef LPWSTR (WINAPI *PFN_GetCommandLineW)(void);
typedef LPSTR  (WINAPI *PFN_GetCommandLineA)(void);
typedef BOOL   (WINAPI *PFN_VirtualProtect)(LPVOID, SIZE_T, DWORD, PDWORD);

static PFN_GetCommandLineW g_orig_GetCommandLineW = NULL;
static PFN_GetCommandLineA g_orig_GetCommandLineA = NULL;
static PFN_VirtualProtect g_orig_VirtualProtect = NULL;
static wchar_t *g_cmdline_w = NULL;
static char    *g_cmdline_a = NULL;

static BOOL WINAPI hooked_VirtualProtect(LPVOID lpAddress, SIZE_T dwSize, DWORD flNewProtect, PDWORD lpflOldProtect) {
    DWORD dummy = 0;
    PDWORD out_prot = lpflOldProtect ? lpflOldProtect : &dummy;
    BOOL ok = g_orig_VirtualProtect
        ? g_orig_VirtualProtect(lpAddress, dwSize, flNewProtect, out_prot)
        : VirtualProtect(lpAddress, dwSize, flNewProtect, out_prot);
    if (ok && lpflOldProtect && *lpflOldProtect == PAGE_WRITECOPY) {
        *lpflOldProtect = PAGE_READWRITE;
    }
    return ok;
}

static LPWSTR WINAPI hooked_GetCommandLineW(void) {
    if (g_cmdline_w) {
        return g_cmdline_w;
    }
    LPWSTR orig = g_orig_GetCommandLineW ? g_orig_GetCommandLineW() : GetCommandLineW();
    if (!orig) {
        return orig;
    }
    if (wcsstr(orig, L"--no-sandbox") != NULL) {
        g_cmdline_w = orig;
        return g_cmdline_w;
    }
    const wchar_t *suffix = L" --no-sandbox";
    size_t len = wcslen(orig) + wcslen(suffix) + 1;
    wchar_t *buf = (wchar_t *)HeapAlloc(GetProcessHeap(), 0, len * sizeof(wchar_t));
    if (!buf) {
        return orig;
    }
    wcscpy(buf, orig);
    wcscat(buf, suffix);
    g_cmdline_w = buf;
    return g_cmdline_w;
}

static LPSTR WINAPI hooked_GetCommandLineA(void) {
    if (g_cmdline_a) {
        return g_cmdline_a;
    }
    LPSTR orig = g_orig_GetCommandLineA ? g_orig_GetCommandLineA() : GetCommandLineA();
    if (!orig) {
        return orig;
    }
    if (strstr(orig, "--no-sandbox") != NULL) {
        g_cmdline_a = orig;
        return g_cmdline_a;
    }
    const char *suffix = " --no-sandbox";
    size_t len = strlen(orig) + strlen(suffix) + 1;
    char *buf = (char *)HeapAlloc(GetProcessHeap(), 0, len);
    if (!buf) {
        return orig;
    }
    strcpy(buf, orig);
    strcat(buf, suffix);
    g_cmdline_a = buf;
    return g_cmdline_a;
}

static void patch_module_iat(HMODULE hMod) {
    if (!hMod) {
        return;
    }
    BYTE *base = (BYTE *)hMod;
    IMAGE_DOS_HEADER *dos = (IMAGE_DOS_HEADER *)base;
    if (dos->e_magic != IMAGE_DOS_SIGNATURE) {
        return;
    }
    IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)(base + dos->e_lfanew);
    if (nt->Signature != IMAGE_NT_SIGNATURE) {
        return;
    }
    IMAGE_DATA_DIRECTORY *dir = &nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    if (!dir->VirtualAddress || !dir->Size) {
        return;
    }

    IMAGE_IMPORT_DESCRIPTOR *imp = (IMAGE_IMPORT_DESCRIPTOR *)(base + dir->VirtualAddress);
    for (; imp->Name != 0; imp++) {
        const char *dll_name = (const char *)(base + imp->Name);
        if (_stricmp(dll_name, "KERNEL32.dll") != 0) {
            continue;
        }
        IMAGE_THUNK_DATA *orig_thunk = (IMAGE_THUNK_DATA *)(base + (imp->OriginalFirstThunk ? imp->OriginalFirstThunk : imp->FirstThunk));
        IMAGE_THUNK_DATA *iat_thunk  = (IMAGE_THUNK_DATA *)(base + imp->FirstThunk);

        for (; orig_thunk->u1.AddressOfData != 0; orig_thunk++, iat_thunk++) {
            if (IMAGE_SNAP_BY_ORDINAL(orig_thunk->u1.Ordinal)) {
                continue;
            }
            IMAGE_IMPORT_BY_NAME *imp_name = (IMAGE_IMPORT_BY_NAME *)(base + orig_thunk->u1.AddressOfData);
            const char *fn_name = (const char *)imp_name->Name;

            void *replacement = NULL;
            if (strcmp(fn_name, "GetCommandLineW") == 0) {
                replacement = (void *)hooked_GetCommandLineW;
            } else if (strcmp(fn_name, "GetCommandLineA") == 0) {
                replacement = (void *)hooked_GetCommandLineA;
            } else if (strcmp(fn_name, "VirtualProtect") == 0) {
                replacement = (void *)hooked_VirtualProtect;
            }
            if (!replacement) {
                continue;
            }

            DWORD old_prot = 0;
            if (VirtualProtect(&iat_thunk->u1.Function, sizeof(ULONG_PTR), PAGE_READWRITE, &old_prot)) {
                iat_thunk->u1.Function = (ULONG_PTR)replacement;
                VirtualProtect(&iat_thunk->u1.Function, sizeof(ULONG_PTR), old_prot, &old_prot);
            }
        }
    }
}

BOOL WINAPI DllMain(HINSTANCE hinstDLL, DWORD fdwReason, LPVOID lpvReserved) {
    (void)lpvReserved;
    if (fdwReason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(hinstDLL);
        HMODULE hK32 = GetModuleHandleW(L"KERNEL32.dll");
        if (hK32) {
            g_orig_GetCommandLineW = (PFN_GetCommandLineW)GetProcAddress(hK32, "GetCommandLineW");
            g_orig_GetCommandLineA = (PFN_GetCommandLineA)GetProcAddress(hK32, "GetCommandLineA");
            g_orig_VirtualProtect  = (PFN_VirtualProtect)GetProcAddress(hK32, "VirtualProtect");
        }
        patch_module_iat(GetModuleHandleW(NULL));
        patch_module_iat(GetModuleHandleW(L"libcef.dll"));
        patch_module_iat(GetModuleHandleW(L"chrome_elf.dll"));
    }
    return TRUE;
}
