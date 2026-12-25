//
//  BpmJob.cpp
//  core/bpm/fb2k
//

#include "bpm/fb2k/BpmJob.h"

#include "fb2k/SdkServices.h"

JL_COMPONENT_BEGIN(bpm)

ReviewModel reviewOf(const AnalysisJob &job) {
    titleformat_object::ptr script;
    titleformat_compiler::get()->compile_safe(script, "[%artist% - ]%title%");

    std::vector<ReviewInput> input;
    input.reserve(job.rows.size());
    for (size_t i = 0; i < job.rows.size(); i++) {
        const metadb_handle_ptr &track = job.tracks[i];
        input.push_back({ job.rows[i], fb2kx::evaluate(script, track), track->get_path() });
    }
    return ReviewModel(std::move(input));
}

JL_COMPONENT_END
