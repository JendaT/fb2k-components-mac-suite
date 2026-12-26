#include "scrobble/WidgetPictures.h"

#include "scrobble/WidgetLinks.h"

JL_COMPONENT_BEGIN(scrobble)

WidgetPicturePtr WidgetPictures::cached(const std::string& url) {
    const WidgetPicturePtr* found = loaded_.get(url);
    return found ? *found : nullptr;
}

void WidgetPictures::load(const std::string& url, std::function<void(const WidgetPicturePtr&)> done) {
    if (!isWebUrl(url)) return;
    HttpRequest request;
    request.url = url;
    request.idleTimeout = kIdleTimeout;
    auto deliver = life_.guard([this, url, done = std::move(done)](const WidgetPicturePtr& picture) {
        loaded_.put(url, picture);
        done(picture);
    });
    http_->send(std::move(request), {}, [executor = executor_, decode = decode_, deliver = std::move(deliver)](Result<HttpResponse> reply) mutable {
        if (!reply) return;                         // any status will do, if a picture came with it
        executor->post(Priority::Default, [executor, decode = std::move(decode), deliver = std::move(deliver), file = std::move(reply.value().body)]() mutable {
            if (WidgetPicturePtr picture = decode(file))
                executor->postMain([deliver = std::move(deliver), picture = std::move(picture)]() mutable { deliver(picture); });
        });
    });
}

JL_COMPONENT_END
