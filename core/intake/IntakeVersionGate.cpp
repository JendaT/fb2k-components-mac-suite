//
//  IntakeVersionGate.cpp
//  foo_jl_intake
//

#include "intake/IntakeVersionGate.h"

JL_COMPONENT_BEGIN(intake)

const char *gateVerdictName(GateVerdict verdict) {
    switch (verdict) {
        case GateVerdict::Pass: return "pass";
        case GateVerdict::DataNotObject: return "data-not-object";
        case GateVerdict::SchemaMissing: return "schema-missing";
        case GateVerdict::SchemaNotInteger: return "schema-not-integer";
        case GateVerdict::SchemaUnsupported: return "schema-unsupported";
    }
    return "?";
}

bool isJsonInteger(const Json &value, long long *out) {
    if (value.type() != Json::Type::Int && value.type() != Json::Type::UInt) return false;
    if (out) *out = *value.numberAsInt();  // from 2^63 on a negative one
    return true;
}

namespace {

const char *jsonKind(const Json &value) {
    switch (value.type()) {
        case Json::Type::Null: return "null";
        case Json::Type::String: return "a string";
        case Json::Type::Array: return "an array";
        case Json::Type::Object: return "an object";
        case Json::Type::Bool: return "a boolean";
        case Json::Type::Int:
        case Json::Type::UInt:
        case Json::Type::Double: return "a non-integer number";
    }
    return "an unknown value";
}

VersionGateResult fail(VersionGateResult r, GateVerdict verdict, std::string detail) {
    r.verdict = verdict;
    r.detail = std::move(detail);
    return r;
}

} // anonymous namespace

VersionGateResult checkVersionGate(const Json &data) {
    VersionGateResult r;
    r.info = parseCliVersionInfo(data);
    if (!data.asObject()) {
        return fail(std::move(r), GateVerdict::DataNotObject,
                    std::string("version data is ") + jsonKind(data) + ", not an object");
    }
    const Json *schema = data.find("schema");
    if (!schema || schema->isNull()) {
        return fail(std::move(r), GateVerdict::SchemaMissing, "version data has no schema");
    }
    long long value = 0;
    if (!isJsonInteger(*schema, &value)) {
        return fail(std::move(r), GateVerdict::SchemaNotInteger,
                    std::string("schema is ") + jsonKind(*schema) + ", not an integer");
    }
    if (value != kSupportedSchema) {
        return fail(std::move(r), GateVerdict::SchemaUnsupported,
                    "schema " + std::to_string(value) + ", supported " + std::to_string(kSupportedSchema));
    }
    r.verdict = GateVerdict::Pass;
    return r;
}

JL_COMPONENT_END
