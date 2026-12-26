//
//  RangeFetch.cpp
//  cloud_streamer
//
//  RangeReader's requests over the network
//

#include "cloud_streamer/RangeFetch.h"
#include "cloud_streamer/RequestFailure.h"
#include "common/Text.h"

JL_COMPONENT_BEGIN(cloud_streamer)

namespace {

RangeResponse responseOf(Result<HttpResponse> answer) {
    RangeResponse response;
    if (!answer) {
        response.message = requestFailure(answer.error());
        return response;
    }
    HttpResponse& http = answer.value();
    response.status = http.status;
    response.totalSize = totalSizeFromContentRange(std::string(header(http.headers, "Content-Range")));
    response.data = std::make_shared<const Bytes>(std::move(http.body));
    return response;
}

} // anonymous namespace

RangeFetch rangeFetchOver(std::shared_ptr<HttpClient> http) {
    return [http = std::move(http)](const std::string& link, uint64_t offset, uint64_t length, RangeCompletion completion) {
        HttpRequest request;
        request.url = link;
        if (length == 0 || !text::isValidUtf8(link) || !checkRequest(request)) {
            RangeResponse response;
            response.message = "the stream's address is not valid";
            completion(response);
            return;
        }
        request.headers = {{"Range", "bytes=" + std::to_string(offset) + "-" + std::to_string(offset + length - 1)},
                           {"Accept-Encoding", "identity"}};
        request.idleTimeout = std::chrono::seconds(15);
        request.totalTimeout = std::chrono::seconds(30);
        http->send(std::move(request), CancelToken(), [completion = std::move(completion)](Result<HttpResponse> answer) {
            completion(responseOf(std::move(answer)));
        });
    };
}

JL_COMPONENT_END
