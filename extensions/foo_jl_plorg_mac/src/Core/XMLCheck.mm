//
//  XMLCheck.mm
//  foo_plorg_mac
//

#include "XMLCheck.h"

#import <Foundation/Foundation.h>

namespace plorg_link {

bool acceptedByXMLParser(std::string_view xml) {
    @autoreleasepool {
        NSData *data = [NSData dataWithBytesNoCopy:(void *)xml.data() length:xml.size() freeWhenDone:NO];
        NSXMLParser *parser = [[NSXMLParser alloc] initWithData:data];
        parser.shouldResolveExternalEntities = NO;
        return [parser parse];
    }
}

} // namespace plorg_link
