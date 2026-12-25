//
//  FileTrash.mm
//  foo_jl_album_art_mac
//

#include "FileTrash.h"
#include "Bridge.h"

bool AlbumArtHasTrash(const std::string &folder) {
    return [NSFileManager.defaultManager URLForDirectory:NSTrashDirectory
                                                inDomain:NSUserDomainMask
                                       appropriateForURL:[NSURL fileURLWithPath:jl::ns(folder) isDirectory:YES]
                                                  create:NO
                                                   error:nil] != nil;
}

jl::Result<std::string> AlbumArtMoveToTrash(const std::string &file) {
    NSURL *place = nil;
    NSError *error = nil;
    if ([NSFileManager.defaultManager trashItemAtURL:[NSURL fileURLWithPath:jl::ns(file) isDirectory:NO] resultingItemURL:&place error:&error]) return jl::str(place.path);
    return jl::Error{jl::ErrorKind::Failed, (int)error.code, jl::str(error.localizedDescription)};
}
