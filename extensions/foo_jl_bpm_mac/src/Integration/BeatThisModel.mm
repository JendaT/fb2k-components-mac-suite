//
//  BeatThisModel.mm
//  foo_jl_bpm_mac
//
//  The bundled Beat This! network (Resources/BeatThisSmall0.mlpackage,
//  compiled by Xcode into the component's Resources) on Core ML, CPU and
//  GPU.
//

#import <CoreML/CoreML.h>

#include "../fb2k_sdk.h"

#include "bpm/LogMelSpectrogram.h"
#include "bpm/NetworkBeats.h"
#include "bpm/fb2k/Platform.h"
#include "fb2k/SdkServices.h"

// Finds the component's bundle (the class name is global in the process)
@interface JLBpmBeatThisBundleAnchor : NSObject
@end
@implementation JLBpmBeatThisBundleAnchor
@end

JL_COMPONENT_BEGIN(bpm)

namespace {

NSString *const kModelName = @"BeatThisSmall0";

// The first `rows` values of a [1, kNetworkChunk] output (float32 as
// converted; double accepted too)
bool copyOutput(MLMultiArray *array, long rows, float *out) {
    if (!array || array.count < rows || array.shape.count < 2) return false;
    const long stride = array.strides.lastObject.longValue;
    const MLMultiArrayDataType type = array.dataType;
    auto read = [&](const void *bytes) {
        for (long r = 0; r < rows; r++) {
            switch (type) {
                case MLMultiArrayDataTypeFloat32: out[r] = static_cast<const float *>(bytes)[r * stride]; break;
                case MLMultiArrayDataTypeDouble: out[r] = static_cast<float>(static_cast<const double *>(bytes)[r * stride]); break;
                default: return false;
            }
        }
        return true;
    };
    if (@available(macOS 12.3, *)) {
        __block bool ok = false;
        [array getBytesWithHandler:^(const void *bytes, NSInteger size) {
            (void)size;
            ok = read(bytes);
        }];
        return ok;
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return read(array.dataPointer);
#pragma clang diagnostic pop
}

Error failure(NSError *error, const char *otherwise) {
    return { ErrorKind::Failed, 0, error ? error.localizedDescription.UTF8String : otherwise };
}

class BeatThisModel final : public BeatNetworkBackend {
public:
    Status load() override {
        @autoreleasepool {
            NSBundle *bundle = [NSBundle bundleForClass:[JLBpmBeatThisBundleAnchor class]];
            NSURL *url = [bundle URLForResource:kModelName withExtension:@"mlmodelc"];
            if (!url) return Error{ ErrorKind::NotFound, 0, {} };
            MLModelConfiguration *config = [[MLModelConfiguration alloc] init];
            // float32 on CPU and GPU picks the same beats as the reference; the
            // Neural Engine computes in float16 and moves some of them
            config.computeUnits = MLComputeUnitsCPUAndGPU;
            NSError *error = nil;
            model_ = [MLModel modelWithContentsOfURL:url configuration:config error:&error];
            if (!model_) return failure(error, "unknown error");
            return std::monostate{};
        }
    }

    Status run(const float *input, std::int64_t rows, float *beat, float *downbeat) override {
        @autoreleasepool {
            NSError *error = nil;
            MLMultiArray *spect = [[MLMultiArray alloc] initWithDataPointer:const_cast<float *>(input)
                                                                      shape:@[ @1, @(kNetworkChunk), @(kMelBands) ]
                                                                   dataType:MLMultiArrayDataTypeFloat32
                                                                    strides:@[ @(kNetworkChunk * static_cast<long>(kMelBands)), @(kMelBands), @1 ]
                                                                deallocator:nil
                                                                      error:&error];
            MLDictionaryFeatureProvider *features =
                spect ? [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{ @"spect" : [MLFeatureValue featureValueWithMultiArray:spect] }
                                                                         error:&error]
                      : nil;
            id<MLFeatureProvider> result = features ? [model_ predictionFromFeatures:features error:&error] : nil;
            const bool ok = result && copyOutput([result featureValueForName:@"beat"].multiArrayValue, rows, beat) &&
                            copyOutput([result featureValueForName:@"downbeat"].multiArrayValue, rows, downbeat);
            if (!ok) return failure(error, "unexpected output");
            return std::monostate{};
        }
    }

private:
    MLModel *model_ = nil;
};

} // namespace

BeatNetwork &beatNetwork() {
    static BeatNetwork *network = new BeatNetwork(std::make_unique<BeatThisModel>(), fb2kx::makeConsoleLog("[BPM]"));
    return *network;
}

JL_COMPONENT_END
