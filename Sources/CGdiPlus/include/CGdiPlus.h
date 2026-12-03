// GDI+ flat API, declared for C so Swift can call it.
//
// Windows SDK's <gdiplus.h> only compiles as C++ (Swift's WinSDK.GDIPlus module
// requires C++ interop), but gdiplus.dll exports a plain C "flat" API. These are
// the subset of its declarations the Windows app uses, with the same names,
// argument order and enum values as gdiplusflat.h / gdiplusenums.h.
#ifndef CGDIPLUS_H
#define CGDIPLUS_H

#include <windows.h>
#include <windef.h>
#include <wtypes.h>
#include <objidl.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef float REAL;
typedef DWORD ARGB;
/// Gdiplus::Status. 0 = Ok.
typedef int GpStatus;

// Opaque GDI+ objects (imported into Swift as OpaquePointer).
typedef struct CGpGraphics CGpGraphics;
typedef struct CGpImage CGpImage;      // also used for bitmaps (GpBitmap derives from GpImage)
typedef struct CGpPen CGpPen;
typedef struct CGpBrush CGpBrush;      // also used for solid fills
typedef struct CGpPath CGpPath;
typedef struct CGpFontFamily CGpFontFamily;
typedef struct CGpFont CGpFont;
typedef struct CGpStringFormat CGpStringFormat;

typedef struct { REAL X; REAL Y; } CGpPointF;
typedef struct { REAL X; REAL Y; REAL Width; REAL Height; } CGpRectF;

// Enums (gdiplusenums.h, gdipluspixelformats.h)
enum {
    CGP_PixelFormat24bppRGB = 0x00021808,   // 8 | (24 << 8) | PixelFormatGDI
    CGP_PixelFormat32bppRGB = 0x00022009,   // 9 | (32 << 8) | PixelFormatGDI
    CGP_PixelFormat32bppARGB = 0x0026200A,  // 10 | (32 << 8) | Alpha | GDI | Canonical
    CGP_PixelFormat32bppPARGB = 0x000E200B, // 11 | (32 << 8) | Alpha | PAlpha | GDI

    CGP_UnitWorld = 0, CGP_UnitPixel = 2,
    CGP_SmoothingModeAntiAlias = 4, CGP_SmoothingModeNone = 3,
    CGP_PixelOffsetModeHalf = 4, CGP_PixelOffsetModeNone = 3,
    CGP_InterpolationModeBilinear = 3, CGP_InterpolationModeNearestNeighbor = 5,
    CGP_InterpolationModeHighQualityBilinear = 6, CGP_InterpolationModeHighQualityBicubic = 7,
    CGP_TextRenderingHintAntiAliasGridFit = 3, CGP_TextRenderingHintAntiAlias = 4,
    CGP_TextRenderingHintClearTypeGridFit = 5,
    CGP_CompositingModeSourceOver = 0, CGP_CompositingModeSourceCopy = 1,
    CGP_CompositingQualityHighQuality = 2,
    CGP_FlushIntentionSync = 1,
    CGP_MatrixOrderPrepend = 0, CGP_MatrixOrderAppend = 1,
    CGP_CombineModeReplace = 0,
    CGP_LineCapFlat = 0, CGP_LineCapRound = 2,
    CGP_DashCapFlat = 0,
    CGP_LineJoinRound = 2,
    CGP_FillModeAlternate = 0, CGP_FillModeWinding = 1,
    CGP_FontStyleRegular = 0, CGP_FontStyleBold = 1,
    CGP_StringFormatFlagsMeasureTrailingSpaces = 0x00000800,
    CGP_StringFormatFlagsNoWrap = 0x00001000,
    CGP_StringFormatFlagsNoClip = 0x00004000,
    CGP_StringAlignmentNear = 0, CGP_StringAlignmentCenter = 1, CGP_StringAlignmentFar = 2,
};

typedef struct {
    UINT32 GdiplusVersion;          // must be 1
    void *DebugEventCallback;
    BOOL SuppressBackgroundThread;
    BOOL SuppressExternalCodecs;
} CGdiplusStartupInput;

GpStatus WINAPI GdiplusStartup(ULONG_PTR *token, const CGdiplusStartupInput *input, void *output);
void WINAPI GdiplusShutdown(ULONG_PTR token);

// Images / bitmaps
GpStatus WINAPI GdipCreateBitmapFromScan0(INT width, INT height, INT stride, INT format, BYTE *scan0, CGpImage **bitmap);
GpStatus WINAPI GdipCloneBitmapAreaI(INT x, INT y, INT width, INT height, INT format, CGpImage *srcBitmap, CGpImage **dstBitmap);
GpStatus WINAPI GdipCreateBitmapFromFile(const WCHAR *filename, CGpImage **bitmap);
GpStatus WINAPI GdipDisposeImage(CGpImage *image);
GpStatus WINAPI GdipGetImageWidth(CGpImage *image, UINT *width);
GpStatus WINAPI GdipGetImageHeight(CGpImage *image, UINT *height);
GpStatus WINAPI GdipGetImageHorizontalResolution(CGpImage *image, REAL *resolution);
GpStatus WINAPI GdipBitmapGetPixel(CGpImage *bitmap, INT x, INT y, ARGB *color);
GpStatus WINAPI GdipBitmapSetResolution(CGpImage *bitmap, REAL xdpi, REAL ydpi);
/// `hicon` receives an HICON. (Handle types are `void *` here: the WinSDK Clang
/// module doesn't make them visible to this header.)
GpStatus WINAPI GdipCreateHICONFromBitmap(CGpImage *bitmap, void **hicon);

// Graphics
GpStatus WINAPI GdipGetImageGraphicsContext(CGpImage *image, CGpGraphics **graphics);
/// `hdc` is an HDC.
GpStatus WINAPI GdipCreateFromHDC(void *hdc, CGpGraphics **graphics);
GpStatus WINAPI GdipDeleteGraphics(CGpGraphics *graphics);
GpStatus WINAPI GdipSetSmoothingMode(CGpGraphics *graphics, INT smoothingMode);
GpStatus WINAPI GdipSetPixelOffsetMode(CGpGraphics *graphics, INT pixelOffsetMode);
GpStatus WINAPI GdipSetInterpolationMode(CGpGraphics *graphics, INT interpolationMode);
GpStatus WINAPI GdipSetTextRenderingHint(CGpGraphics *graphics, INT mode);
GpStatus WINAPI GdipSetCompositingMode(CGpGraphics *graphics, INT compositingMode);
GpStatus WINAPI GdipSetCompositingQuality(CGpGraphics *graphics, INT compositingQuality);
GpStatus WINAPI GdipGraphicsClear(CGpGraphics *graphics, ARGB color);
GpStatus WINAPI GdipFlush(CGpGraphics *graphics, INT intention);
GpStatus WINAPI GdipTranslateWorldTransform(CGpGraphics *graphics, REAL dx, REAL dy, INT order);
GpStatus WINAPI GdipScaleWorldTransform(CGpGraphics *graphics, REAL sx, REAL sy, INT order);
GpStatus WINAPI GdipResetWorldTransform(CGpGraphics *graphics);
GpStatus WINAPI GdipSetClipRect(CGpGraphics *graphics, REAL x, REAL y, REAL width, REAL height, INT combineMode);
GpStatus WINAPI GdipResetClip(CGpGraphics *graphics);

// Pens and brushes
GpStatus WINAPI GdipCreatePen1(ARGB color, REAL width, INT unit, CGpPen **pen);
GpStatus WINAPI GdipDeletePen(CGpPen *pen);
GpStatus WINAPI GdipSetPenLineCap197819(CGpPen *pen, INT startCap, INT endCap, INT dashCap);
GpStatus WINAPI GdipSetPenLineJoin(CGpPen *pen, INT lineJoin);
GpStatus WINAPI GdipSetPenDashArray(CGpPen *pen, const REAL *dash, INT count);
GpStatus WINAPI GdipSetPenDashOffset(CGpPen *pen, REAL offset);
GpStatus WINAPI GdipCreateSolidFill(ARGB color, CGpBrush **brush);
GpStatus WINAPI GdipDeleteBrush(CGpBrush *brush);

// Drawing
GpStatus WINAPI GdipDrawLine(CGpGraphics *graphics, CGpPen *pen, REAL x1, REAL y1, REAL x2, REAL y2);
GpStatus WINAPI GdipDrawLines(CGpGraphics *graphics, CGpPen *pen, const CGpPointF *points, INT count);
GpStatus WINAPI GdipDrawRectangle(CGpGraphics *graphics, CGpPen *pen, REAL x, REAL y, REAL width, REAL height);
GpStatus WINAPI GdipFillRectangle(CGpGraphics *graphics, CGpBrush *brush, REAL x, REAL y, REAL width, REAL height);
GpStatus WINAPI GdipDrawEllipse(CGpGraphics *graphics, CGpPen *pen, REAL x, REAL y, REAL width, REAL height);
GpStatus WINAPI GdipFillEllipse(CGpGraphics *graphics, CGpBrush *brush, REAL x, REAL y, REAL width, REAL height);
GpStatus WINAPI GdipFillPolygon2(CGpGraphics *graphics, CGpBrush *brush, const CGpPointF *points, INT count);
GpStatus WINAPI GdipDrawPolygon(CGpGraphics *graphics, CGpPen *pen, const CGpPointF *points, INT count);
GpStatus WINAPI GdipDrawImageRectI(CGpGraphics *graphics, CGpImage *image, INT x, INT y, INT width, INT height);
GpStatus WINAPI GdipDrawImageRect(CGpGraphics *graphics, CGpImage *image, REAL x, REAL y, REAL width, REAL height);

// Paths
GpStatus WINAPI GdipCreatePath(INT brushMode, CGpPath **path);
GpStatus WINAPI GdipDeletePath(CGpPath *path);
GpStatus WINAPI GdipAddPathArc(CGpPath *path, REAL x, REAL y, REAL width, REAL height, REAL startAngle, REAL sweepAngle);
GpStatus WINAPI GdipAddPathLine(CGpPath *path, REAL x1, REAL y1, REAL x2, REAL y2);
GpStatus WINAPI GdipAddPathBezier(CGpPath *path, REAL x1, REAL y1, REAL x2, REAL y2, REAL x3, REAL y3, REAL x4, REAL y4);
GpStatus WINAPI GdipStartPathFigure(CGpPath *path);
GpStatus WINAPI GdipClosePathFigure(CGpPath *path);
GpStatus WINAPI GdipFillPath(CGpGraphics *graphics, CGpBrush *brush, CGpPath *path);
GpStatus WINAPI GdipDrawPath(CGpGraphics *graphics, CGpPen *pen, CGpPath *path);

// Text
GpStatus WINAPI GdipCreateFontFamilyFromName(const WCHAR *name, void *fontCollection, CGpFontFamily **fontFamily);
GpStatus WINAPI GdipDeleteFontFamily(CGpFontFamily *fontFamily);
GpStatus WINAPI GdipCreateFont(const CGpFontFamily *fontFamily, REAL emSize, INT style, INT unit, CGpFont **font);
GpStatus WINAPI GdipDeleteFont(CGpFont *font);
GpStatus WINAPI GdipStringFormatGetGenericTypographic(CGpStringFormat **format);
GpStatus WINAPI GdipCloneStringFormat(const CGpStringFormat *format, CGpStringFormat **newFormat);
GpStatus WINAPI GdipDeleteStringFormat(CGpStringFormat *format);
GpStatus WINAPI GdipGetStringFormatFlags(const CGpStringFormat *format, INT *flags);
GpStatus WINAPI GdipSetStringFormatFlags(CGpStringFormat *format, INT flags);
GpStatus WINAPI GdipSetStringFormatAlign(CGpStringFormat *format, INT align);
GpStatus WINAPI GdipSetStringFormatLineAlign(CGpStringFormat *format, INT align);
GpStatus WINAPI GdipDrawString(CGpGraphics *graphics, const WCHAR *string, INT length, const CGpFont *font,
                               const CGpRectF *layoutRect, const CGpStringFormat *stringFormat, const CGpBrush *brush);
GpStatus WINAPI GdipMeasureString(CGpGraphics *graphics, const WCHAR *string, INT length, const CGpFont *font,
                                  const CGpRectF *layoutRect, const CGpStringFormat *stringFormat,
                                  CGpRectF *boundingBox, INT *codepointsFitted, INT *linesFilled);

// Helpers implemented in CGdiPlus.c

/// Starts GDI+ 1.0 with default options. Returns the GDI+ status (0 = Ok).
GpStatus CGdipStartup(ULONG_PTR *token);

/// Encodes `image` as PNG into a newly malloc'ed buffer. Free it with CGdipFree.
/// Returns 0 on success, a GDI+ status or -1 on failure.
int CGdipEncodePNG(CGpImage *image, unsigned char **outBytes, unsigned int *outLength);
void CGdipFree(void *pointer);

#ifdef __cplusplus
}
#endif

#endif
