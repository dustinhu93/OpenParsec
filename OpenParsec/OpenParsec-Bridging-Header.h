//
//  Use this file to import your target's public headers that you would like to expose to Swift.
//

#import "audio.h"

#ifdef __cplusplus
extern "C" {
#endif

extern void *g_parsec_metal_device;
int install_parsec_metal_fix(void);

#ifdef __cplusplus
}
#endif
