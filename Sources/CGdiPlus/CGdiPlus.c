#include "CGdiPlus.h"

#include <stdlib.h>
#include <string.h>

// {557CF406-1A04-11D3-9A73-0000F81EF32E}: GDI+'s built-in PNG encoder.
static const CLSID kPNGEncoder = {0x557cf406, 0x1a04, 0x11d3, {0x9a, 0x73, 0x00, 0x00, 0xf8, 0x1e, 0xf3, 0x2e}};

GpStatus WINAPI GdipSaveImageToStream(CGpImage *image, IStream *stream, const CLSID *clsidEncoder, const void *encoderParams);

GpStatus CGdipStartup(ULONG_PTR *token) {
    CGdiplusStartupInput input;
    input.GdiplusVersion = 1;
    input.DebugEventCallback = NULL;
    input.SuppressBackgroundThread = FALSE;
    input.SuppressExternalCodecs = FALSE;
    return GdiplusStartup(token, &input, NULL);
}

int CGdipEncodePNG(CGpImage *image, unsigned char **outBytes, unsigned int *outLength) {
    *outBytes = NULL;
    *outLength = 0;

    IStream *stream = NULL;
    if (FAILED(CreateStreamOnHGlobal(NULL, TRUE, &stream))) return -1;

    int result = GdipSaveImageToStream(image, stream, &kPNGEncoder, NULL);
    if (result == 0) {
        HGLOBAL global = NULL;
        if (SUCCEEDED(GetHGlobalFromStream(stream, &global))) {
            STATSTG stat;
            memset(&stat, 0, sizeof(stat));
            void *data = GlobalLock(global);
            if (data && SUCCEEDED(stream->lpVtbl->Stat(stream, &stat, STATFLAG_NONAME))) {
                unsigned int length = (unsigned int)stat.cbSize.QuadPart;
                unsigned char *copy = (unsigned char *)malloc(length > 0 ? length : 1);
                if (copy) {
                    memcpy(copy, data, length);
                    *outBytes = copy;
                    *outLength = length;
                } else {
                    result = -1;
                }
            } else {
                result = -1;
            }
            if (data) GlobalUnlock(global);
        } else {
            result = -1;
        }
    }
    stream->lpVtbl->Release(stream);
    return result;
}

void CGdipFree(void *pointer) {
    free(pointer);
}
