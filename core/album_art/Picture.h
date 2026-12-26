#pragma once

#include "common/Drawing.h"

JL_COMPONENT_BEGIN(album_art)

// A picture as a service sent it. It is saved byte for byte.
enum class PictureFormat { Jpeg, Png, Other };                     // Other: GIF, WebP, BMP, TIFF, HEIF or AVIF

struct Picture {
    SharedBytes bytes;
    PictureFormat format = PictureFormat::Jpeg;
    Size pixels;                                                   // the true ones, upright
    std::string url;                                               // where it came from
    bool thumbnail = false;                                        // the small one stands in for the whole
};

std::optional<PictureFormat> pictureFormat(ByteView file);         // by the first bytes. None: no picture, as an error page
const char* pictureExtension(PictureFormat format);                // "jpg" or "png"

// Of a whole file; Malformed for one that was cut off. Other becomes a JPEG, since not every player and tag takes it. Any
// thread, if the codec allows it. Without a url.
Result<Picture> readPicture(SharedBytes file, ImageCodec& codec);

JL_COMPONENT_END
