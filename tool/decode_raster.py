#!/usr/bin/env python3
"""Decodes a URF or PWG raster with libcups, a separate implementation from the app's writer.

Usage: decode_raster.py job.ras out-prefix     (writes out-prefix-N.ppm or .pgm, prints headers)
"""
import ctypes as c
import json
import os
import sys

cups = c.CDLL("libcups.so.2")
U = c.c_uint


class Header(c.Structure):
    _fields_ = [
        ("MediaClass", c.c_char * 64), ("MediaColor", c.c_char * 64), ("MediaType", c.c_char * 64),
        ("OutputType", c.c_char * 64), ("AdvanceDistance", U), ("AdvanceMedia", U), ("Collate", U),
        ("CutMedia", U), ("Duplex", U), ("HWResolution", U * 2), ("ImagingBoundingBox", U * 4),
        ("InsertSheet", U), ("Jog", U), ("LeadingEdge", U), ("Margins", U * 2), ("ManualFeed", U),
        ("MediaPosition", U), ("MediaWeight", U), ("MirrorPrint", U), ("NegativePrint", U),
        ("NumCopies", U), ("Orientation", U), ("OutputFaceUp", U), ("PageSize", U * 2),
        ("Separations", U), ("TraySwitch", U), ("Tumble", U), ("cupsWidth", U), ("cupsHeight", U),
        ("cupsMediaType", U), ("cupsBitsPerColor", U), ("cupsBitsPerPixel", U),
        ("cupsBytesPerLine", U), ("cupsColorOrder", U), ("cupsColorSpace", U),
        ("cupsCompression", U), ("cupsRowCount", U), ("cupsRowFeed", U), ("cupsRowStep", U),
        ("cupsNumColors", U), ("cupsBorderlessScalingFactor", c.c_float),
        ("cupsPageSize", c.c_float * 2), ("cupsImagingBBox", c.c_float * 4), ("cupsInteger", U * 16),
        ("cupsReal", c.c_float * 16), ("cupsString", (c.c_char * 64) * 16),
        ("cupsMarkerType", c.c_char * 64), ("cupsRenderingIntent", c.c_char * 64),
        ("cupsPageSizeName", c.c_char * 64),
    ]


cups.cupsRasterOpen.restype = c.c_void_p
cups.cupsRasterReadHeader2.argtypes = [c.c_void_p, c.POINTER(Header)]
cups.cupsRasterReadPixels.argtypes = [c.c_void_p, c.c_char_p, U]
cups.cupsRasterErrorString.restype = c.c_char_p

fd = os.open(sys.argv[1], os.O_RDONLY)
ras = cups.cupsRasterOpen(fd, 0)
if not ras:
    sys.exit("cannot open: %s" % cups.cupsRasterErrorString())
page = 0
h = Header()
while cups.cupsRasterReadHeader2(ras, c.byref(h)):
    page += 1
    size = h.cupsBytesPerLine * h.cupsHeight
    buf = c.create_string_buffer(size)
    got = 0
    line = c.create_string_buffer(h.cupsBytesPerLine)
    for y in range(h.cupsHeight):
        n = cups.cupsRasterReadPixels(ras, line, h.cupsBytesPerLine)
        if n != h.cupsBytesPerLine:
            sys.exit("page %d: row %d is short" % (page, y))
        c.memmove(c.addressof(buf) + got, line, n)
        got += n
    grey = h.cupsBitsPerPixel == 8
    name = "%s-%d.%s" % (sys.argv[2], page, "pgm" if grey else "ppm")
    with open(name, "wb") as f:
        f.write(b"%s\n%d %d\n255\n" % (b"P5" if grey else b"P6", h.cupsWidth, h.cupsHeight))
        f.write(buf.raw[:size])
    print(json.dumps(dict(page=page, file=name, width=h.cupsWidth, height=h.cupsHeight, bpp=h.cupsBitsPerPixel,
                          dpi=h.HWResolution[0], space=h.cupsColorSpace, duplex=h.Duplex, tumble=h.Tumble,
                          total=h.cupsInteger[0], media=h.cupsPageSizeName.decode())))
rest = os.read(fd, 1)
if page == 0:
    sys.exit("no pages: %s" % cups.cupsRasterErrorString())
