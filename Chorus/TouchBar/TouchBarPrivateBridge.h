//
//  TouchBarPrivateBridge.h
//  Chorus
//
//  Declarations for private system-modal Touch Bar selectors / DFR helpers.
//
//  STATUS (P2, 2026-11-24): ABI NOT VERIFIED for the target macOS runtime.
//  No pinned Apple / Pock / MTMR declaration matching this OS encoding is on
//  file. Production Swift code must NOT call through these prototypes, must
//  NOT dlsym-cast function pointers, and must keep presentation disabled with
//  reason `abiUnverified`. This header exists so a future verified gate can
//  import fixed signatures without guessing.
//
//  Do not link DFRFoundation statically. Do not treat selector presence or
//  method_getTypeEncoding as a C ABI proof.
//

#import <Foundation/Foundation.h>

#if defined(__cplusplus)
extern "C" {
#endif

// Optional DFRFoundation symbols — signatures unverified; listed for documentation only.
// typedef void (*DFRElementSetControlStripPresenceForIdentifier_t)(CFStringRef, Boolean);
// typedef Boolean (*DFRSystemModalShowsCloseBoxWhenFrontMost_t)(Boolean);
// typedef pid_t (*DFRGetServerPID_t)(void);

#if defined(__cplusplus)
}
#endif
