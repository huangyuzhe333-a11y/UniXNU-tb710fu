// SPDX-License-Identifier: BSD-2-Clause-Patent
// clang -O2 -framework CoreGraphics -framework CoreFoundation tb710fu-dp-mode.m -o dp-mode
// dp-mode [list | 1920x1080@120 | 2560x1440@120 | 3840x2160@60]
// Only existing physical modes on the single external display. No EDID overrides.
#include <CoreGraphics/CoreGraphics.h>
#include "tb710fu-touch-suite/TB710FUDisplay.h"
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/sysctl.h>
#include <unistd.h>

static volatile sig_atomic_t interrupted;
static void cancel(int sig) { interrupted = sig; }

static CGDirectDisplayID external(void) {
    char buf[2048];
    size_t size = sizeof(buf);
    if (sysctlbyname("kern.tb710fu_dp_status", buf, &size, NULL, 0) || !size ||
        size > sizeof(buf) || !memchr(buf, 0, size) || strncmp(buf, "stage=5 ", 8) || !strstr(buf, " hpd=1 ") ||
        !strstr(buf, "ext=(conn=1 ") || !strstr(buf, " bist=0 ")) return 0;
    // Some board revisions do not set Apple's built-in flag. Never infer
    // the external head solely from its position, resolution or main status.
    const CGDirectDisplayID panel = tb710fuBuiltinDisplayID();
    if (!panel || (!CGDisplayIsBuiltin(panel) && CGDisplayVendorNumber(panel) != 0x30ae)) return 0;
    CGDirectDisplayID ids[16], result = 0;
    uint32_t count = 0;
    if (CGGetOnlineDisplayList(16, ids, &count) || count >= 16) return 0;
    if (count != 2 || (ids[0] != panel && ids[1] != panel)) return 0;
    for (unsigned i = 0; i < count; ++i) {
        const CGDirectDisplayID d = ids[i];
        if (d == panel || CGDisplayIsBuiltin(d)) continue;
        if (result || !CGDisplayIsActive(d) || CGDisplayIsInMirrorSet(d)) return 0;
        result = d;
    }
    return result;
}

static bool nativeMode(CGDisplayModeRef m, char label[64]) {
    size_t w = CGDisplayModeGetPixelWidth(m), h = CGDisplayModeGetPixelHeight(m);
    double hz = CGDisplayModeGetRefreshRate(m);
    if (!w || !h || CGDisplayModeGetWidth(m) != w || CGDisplayModeGetHeight(m) != h ||
        !CGDisplayModeIsUsableForDesktopGUI(m) || !isfinite(hz) || hz <= 0 || hz > 144.5) return false;
    snprintf(label, 64, "%zux%zu@%.0f", w, h, hz);
    return true;
}

static bool current(CGDirectDisplayID d, CGDisplayModeRef expected) {
    CGDisplayModeRef active = CGDisplayCopyDisplayMode(d);
    if (!active) return false;
    bool same = CGDisplayModeGetIODisplayModeID(active) == CGDisplayModeGetIODisplayModeID(expected);
    CGDisplayModeRelease(active);
    return same;
}

static CGError apply(CGDirectDisplayID d, CGDisplayModeRef m) {
    CGDisplayConfigRef c = NULL;
    CGError err = CGBeginDisplayConfiguration(&c);
    if (err) return err;
    err = CGConfigureDisplayWithDisplayMode(c, d, m, NULL);
    if (err) { CGCancelDisplayConfiguration(c); return err; }
    return CGCompleteDisplayConfiguration(c, kCGConfigureForSession);
}

static int preview(CGDirectDisplayID d, CGDisplayModeRef old, CGDisplayModeRef next) {
    if (current(d, next)) { puts("Already active."); return 0; }
    if (!isatty(STDIN_FILENO)) { fputs("Use a terminal for preview.\n", stderr); return 2; }
    signal(SIGINT, cancel); signal(SIGHUP, cancel); signal(SIGTERM, cancel);
    signal(SIGPIPE, SIG_IGN);
    if (external() != d || !current(d, old) || interrupted) return 3;
    CGError err = apply(d, next);
    if (err) { fprintf(stderr, "CoreGraphics rejected the change (%d).\n", err); return 4; }
    // Keep only with explicit confirmation. Don't revert a later manual change
    // or issue a global reset, which would also change the built-in panel.
    if (!interrupted && current(d, next)) {
        puts("Type y then Return within 8 seconds to keep for this login; otherwise revert.");
        fflush(stdout);
        struct pollfd fd = {STDIN_FILENO, POLLIN, 0};
        char reply[16];
        if (poll(&fd, 1, 8000) > 0 && (fd.revents & POLLIN) &&
            read(STDIN_FILENO, reply, sizeof(reply)) == 2 && reply[0] == 'y' && reply[1] == '\n' &&
            !interrupted && external() == d && current(d, next)) return 0;
    }
    if (external() != d || !current(d, next)) {
        fputs("Display changed or unavailable. No further write; check current mode.\n", stderr);
        return 5;
    }
    if (apply(d, old) || !current(d, old)) { fputs("Restore not confirmed.\n", stderr); return 6; }
    puts("Original mode restored.");
    return 0;
}

int main(int argc, char **argv) {
    if (argc > 2) { fputs("Usage: dp-mode [list | WIDTHxHEIGHT@HZ]\n", stderr); return 2; }
    const bool list = argc == 1 || !strcmp(argv[1], "list");
    const CGDirectDisplayID d = external();
    if (!d) { fputs("Need one active, unmirrored TB710FU DP display.\n", stderr); return 3; }
    CFArrayRef modes = CGDisplayCopyAllDisplayModes(d, NULL);
    if (!modes) return 3;
    CGDisplayModeRef old = CGDisplayCopyDisplayMode(d), next = NULL;
    if (!old) { CFRelease(modes); return 3; }
    unsigned hits = 0;
    for (CFIndex i = 0; i < CFArrayGetCount(modes); ++i) {
        CGDisplayModeRef m = (CGDisplayModeRef)CFArrayGetValueAtIndex(modes, i);
        char label[64];
        if (!nativeMode(m, label)) continue;
        if (list) printf("%c %-18s %.3f Hz\n", CGDisplayModeGetIODisplayModeID(old) ==
                         CGDisplayModeGetIODisplayModeID(m) ? '*' : ' ', label, CGDisplayModeGetRefreshRate(m));
        else if (!strcmp(label, argv[1])) { next = m; ++hits; }
    }
    int rc = 0;
    if (!list && hits != 1) { fputs("Missing or ambiguous mode. Run dp-mode list.\n", stderr); rc = 2; }
    else if (!list) rc = preview(d, old, next);
    CGDisplayModeRelease(old);
    CFRelease(modes);
    return rc;
}
