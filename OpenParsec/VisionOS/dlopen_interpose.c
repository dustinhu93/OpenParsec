// Runtime patch for ParsecSDK's Metal renderer on visionOS.
//
// Root cause: client_render_frame in the SDK hardcodes x2=#0x0 (nil) as the
// MTLDevice argument when calling MTY_RendererDrawQuad for Metal rendering.
// This nil propagates into mty_metal_create, causing all Metal resource
// creation to silently no-op (ObjC nil-messaging), resulting in a crash
// when the renderer later tries to use nil pipeline state.
//
// Fix: at startup, replace the two function pointers in the SDK's DATA-section
// dispatch table (mty_metal_create and mty_metal_ui_create) with wrappers
// that substitute a real MTLDevice stored in g_parsec_metal_device.

#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include <sys/mman.h>
#include <mach/mach.h>

// Exported so Swift can set this before calling install_parsec_metal_fix.
void *g_parsec_metal_device = NULL;

// Link-time addresses from binary analysis of ParsecSDK (visionOS arm64 slice).
// fileoffset == vmaddr in this binary, so slide = runtime - link.
#define LINK_ParsecClientMetalRenderFrame  0x7ac4cULL
#define LINK_mty_metal_create              0x2675cULL
#define LINK_mty_metal_ui_create           0x277f4ULL
// Offsets of the DATA-section function table entries that hold the above pointers.
#define LINK_ftable_metal_create_entry     0xac7f0ULL
#define LINK_ftable_metal_ui_create_entry  0xac8c0ULL

// Forward all integer/pointer args beyond device (max 7 in ARM64 x1-x7).
// We don't know the exact signature of these internal functions, so we forward
// all possible register-passed integer/pointer arguments to be safe.
typedef void *(*metal_create_fn)(void *, uintptr_t, uintptr_t, uintptr_t,
                                  uintptr_t, uintptr_t, uintptr_t, uintptr_t);
typedef void *(*metal_ui_create_fn)(void *, uintptr_t, uintptr_t, uintptr_t,
                                     uintptr_t, uintptr_t, uintptr_t, uintptr_t);

static metal_create_fn    orig_metal_create    = NULL;
static metal_ui_create_fn orig_metal_ui_create = NULL;

// Wrappers: ignore the nil device passed by the SDK, use our real one.
// All other args are forwarded as-is.
static void *parsec_metal_create_fixed(void *nil_device,
    uintptr_t a1, uintptr_t a2, uintptr_t a3,
    uintptr_t a4, uintptr_t a5, uintptr_t a6, uintptr_t a7) {
    fprintf(stderr, "[ParsecFix] mty_metal_create intercepted — injecting real device\n");
    return orig_metal_create(g_parsec_metal_device, a1, a2, a3, a4, a5, a6, a7);
}

static void *parsec_metal_ui_create_fixed(void *nil_device,
    uintptr_t a1, uintptr_t a2, uintptr_t a3,
    uintptr_t a4, uintptr_t a5, uintptr_t a6, uintptr_t a7) {
    fprintf(stderr, "[ParsecFix] mty_metal_ui_create intercepted — injecting real device\n");
    return orig_metal_ui_create(g_parsec_metal_device, a1, a2, a3, a4, a5, a6, a7);
}

// Patch a single function pointer in the (writable) DATA section.
// target_ptr: address of the 8-byte slot to overwrite.
// new_fn:     replacement function pointer.
// orig_out:   receives the original pointer (may be NULL).
static int patch_function_pointer(void **target_ptr, void *new_fn, void **orig_out) {
    // The DATA segment should already be writable, but use vm_protect to be safe.
    vm_address_t page     = (vm_address_t)target_ptr & ~(vm_page_size - 1);
    kern_return_t kr = vm_protect(mach_task_self(), page, vm_page_size,
                                  FALSE, VM_PROT_READ | VM_PROT_WRITE);
    if (kr != KERN_SUCCESS) {
        fprintf(stderr, "[ParsecFix] vm_protect failed: %d\n", kr);
        return -1;
    }

    if (orig_out) *orig_out = *target_ptr;
    *target_ptr = new_fn;

    // Flush i-cache so the patched pointer is visible to the instruction fetch unit.
    __builtin___clear_cache((char *)target_ptr, (char *)target_ptr + sizeof(void *));
    return 0;
}

// Call this once from Swift after creating your MTLDevice and storing it in
// g_parsec_metal_device.  Returns 0 on success.
int install_parsec_metal_fix(void) {
    static int already_installed = 0;
    if (already_installed) {
        fprintf(stderr, "[ParsecFix] Already installed, skipping re-patch\n");
        return 0;
    }
    already_installed = 1;

    if (!g_parsec_metal_device) {
        fprintf(stderr, "[ParsecFix] g_parsec_metal_device is NULL — call this after setting it\n");
        return -1;
    }

    // Resolve runtime address of ParsecClientMetalRenderFrame to compute slide.
    void *anchor = dlsym(RTLD_DEFAULT, "ParsecClientMetalRenderFrame");
    if (!anchor) {
        fprintf(stderr, "[ParsecFix] dlsym(ParsecClientMetalRenderFrame) failed: %s\n", dlerror());
        return -2;
    }

    uint64_t slide = (uint64_t)(uintptr_t)anchor - LINK_ParsecClientMetalRenderFrame;
    fprintf(stderr, "[ParsecFix] SDK slide: 0x%llx\n", (unsigned long long)slide);

    void **create_entry    = (void **)(uintptr_t)(LINK_ftable_metal_create_entry    + slide);
    void **ui_create_entry = (void **)(uintptr_t)(LINK_ftable_metal_ui_create_entry + slide);

    fprintf(stderr, "[ParsecFix] create entry @ %p  -> %p\n", create_entry,    *create_entry);
    fprintf(stderr, "[ParsecFix] ui_create entry @ %p -> %p\n", ui_create_entry, *ui_create_entry);

    // Verify the slots still contain the expected original addresses.
    uint64_t expected_create    = LINK_mty_metal_create    + slide;
    uint64_t expected_ui_create = LINK_mty_metal_ui_create + slide;

    if ((uint64_t)(uintptr_t)*create_entry != expected_create) {
        fprintf(stderr, "[ParsecFix] WARNING: create entry mismatch (expected 0x%llx, got %p)\n",
                (unsigned long long)expected_create, *create_entry);
    }
    if ((uint64_t)(uintptr_t)*ui_create_entry != expected_ui_create) {
        fprintf(stderr, "[ParsecFix] WARNING: ui_create entry mismatch (expected 0x%llx, got %p)\n",
                (unsigned long long)expected_ui_create, *ui_create_entry);
    }

    if (patch_function_pointer(create_entry,    parsec_metal_create_fixed,    (void **)&orig_metal_create)    != 0) return -3;
    if (patch_function_pointer(ui_create_entry, parsec_metal_ui_create_fixed, (void **)&orig_metal_ui_create) != 0) return -4;

    fprintf(stderr, "[ParsecFix] Function table patched successfully\n");
    return 0;
}

