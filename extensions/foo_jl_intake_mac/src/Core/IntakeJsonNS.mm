//
//  IntakeJsonNS.mm
//  foo_jl_intake
//

#include "IntakeJsonNS.h"

namespace intake JL_HIDDEN {

namespace {

NSString *stringFor(const std::string &text) {
    NSString *out = [[NSString alloc] initWithBytes:text.data() length:text.size() encoding:NSUTF8StringEncoding];
    // That drops a U+FEFF at the start.
    return text.starts_with("\uFEFF") ? [@"\uFEFF" stringByAppendingString:out] : out;
}

id valueFor(const Json &value) {
    if (const std::string *text = value.asString()) return stringFor(*text);
    if (const Json::Array *list = value.asArray()) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:list->size()];
        for (const Json &item : *list) [out addObject:valueFor(item)];
        return out;
    }
    if (const Json::Object *members = value.asObject()) {
        NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:members->size()];
        for (const Json::Member &m : *members) out[stringFor(m.key)] = valueFor(m.value);
        return out;
    }
    // Numbers, booleans and null by their text: Foundation picks the class.
    const std::string text = writeJson(value);
    return [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:text.data() length:text.size()]
                                           options:NSJSONReadingFragmentsAllowed
                                             error:nil]
               ?: [NSNull null];
}

} // anonymous namespace

id foundationValue(const Json &value) {
    return value.isNull() ? nil : valueFor(value);
}

} // namespace intake
