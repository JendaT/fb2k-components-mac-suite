//
//  ApiUrls.cpp
//

#include "tidal/ApiUrls.h"

#include "common/Url.h"

JL_COMPONENT_BEGIN(tidal)

std::string formEncode(std::string_view value) { return url::encode(value, url::Allowed::Query, "&+?/"); }

std::string queryValueEncode(std::string_view value) { return url::encode(value, url::Allowed::Query, "&=+?/"); }

std::string formBody(const FormFields &fields) {
    std::string body;
    for (const auto &[name, value] : fields) {
        if (!body.empty()) body += '&';
        body += formEncode(name) + "=" + formEncode(value);
    }
    return body;
}

std::string withCountryCode(std::string url, std::string_view countryCode) {
    const std::size_t question = url.find('?');
    if (question != std::string::npos) {
        std::string_view query = std::string_view(url).substr(question + 1);
        while (!query.empty()) {
            const std::string_view item = query.substr(0, query.find('&'));
            if (item.substr(0, item.find('=')) == "countryCode") return url;
            query.remove_prefix(std::min(query.size(), item.size() + 1));
        }
    }
    url += question == std::string::npos ? '?' : '&';
    return url + "countryCode=" + queryValueEncode(countryCode);
}

JL_COMPONENT_END
