#include <string.h>

static int is_edge_pip_origin(const char *origin) {
    if (strcmp(origin, "chrome-extension://" EDGE_PIP_BUNDLED_ID "/") == 0) return 1;
#ifdef EDGE_PIP_EDGE_STORE_ID
    if (strcmp(origin, "chrome-extension://" EDGE_PIP_EDGE_STORE_ID "/") == 0) return 1;
#endif
#ifdef EDGE_PIP_CHROME_STORE_ID
    if (strcmp(origin, "chrome-extension://" EDGE_PIP_CHROME_STORE_ID "/") == 0) return 1;
#endif
    return 0;
}
