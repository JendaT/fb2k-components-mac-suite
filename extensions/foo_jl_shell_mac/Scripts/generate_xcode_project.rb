#!/usr/bin/env ruby
# Generate Xcode project for foo_jl_shell (prototype)
#
# Same structure as the other JL components' generators. Prototype difference:
# the version is read from src/Integration/ComponentInfo.h (SHELL_VERSION)
# until the shell is registered in shared/version.h.

require 'fileutils'
require 'securerandom'
require_relative '../../../shared/sdk_config'

# Generate UUID for Xcode (24 character hex string)
def generate_uuid
  SecureRandom.hex(12).upcase
end

# Project configuration
PROJECT_NAME = "foo_jl_shell"
BUNDLE_ID = "com.foobar2000.foo-jl-shell"
SDK_PATH = Fb2kSdk.path

component_info = File.read("src/Integration/ComponentInfo.h")
COMPONENT_VERSION = component_info[/#define\s+SHELL_VERSION\s+"([^"]+)"/, 1]
abort("ERROR: SHELL_VERSION not found in src/Integration/ComponentInfo.h") unless COMPONENT_VERSION
BUILD_NUMBER = 1

# Generate all the UUIDs we'll need
uuid_project = generate_uuid
uuid_main_group = generate_uuid
uuid_products_group = generate_uuid
uuid_target = generate_uuid
uuid_native_target = generate_uuid
uuid_build_config_list_project = generate_uuid
uuid_build_config_list_target = generate_uuid
uuid_debug_config_project = generate_uuid
uuid_release_config_project = generate_uuid
uuid_debug_config_target = generate_uuid
uuid_release_config_target = generate_uuid
uuid_sources_build_phase = generate_uuid
uuid_frameworks_build_phase = generate_uuid
uuid_resources_build_phase = generate_uuid
uuid_product = generate_uuid

# Source file groups
uuid_src_group = generate_uuid
uuid_core_group = generate_uuid
uuid_ui_group = generate_uuid
uuid_integration_group = generate_uuid
uuid_resources_group = generate_uuid

# Framework references
uuid_cocoa_framework = generate_uuid
uuid_cocoa_framework_ref = generate_uuid
uuid_quartz_framework = generate_uuid
uuid_quartz_framework_ref = generate_uuid
uuid_security_framework = generate_uuid
uuid_security_framework_ref = generate_uuid
uuid_sqlite_lib = generate_uuid
uuid_sqlite_lib_ref = generate_uuid
uuid_compression_lib = generate_uuid
uuid_compression_lib_ref = generate_uuid
uuid_zlib = generate_uuid
uuid_zlib_ref = generate_uuid
uuid_frameworks_group = generate_uuid

# SDK libraries
uuid_sdk_lib = generate_uuid
uuid_sdk_lib_ref = generate_uuid
uuid_helpers_lib = generate_uuid
uuid_helpers_lib_ref = generate_uuid
uuid_component_client_lib = generate_uuid
uuid_component_client_lib_ref = generate_uuid
uuid_shared_lib = generate_uuid
uuid_shared_lib_ref = generate_uuid
uuid_pfc_lib = generate_uuid
uuid_pfc_lib_ref = generate_uuid

# Collect source files
core_files = Dir.glob("src/Core/*.{cpp,h,mm}").map { |f| File.basename(f) }
ui_files = Dir.glob("src/UI/*.{cpp,h,mm}").map { |f| File.basename(f) }
integration_files = Dir.glob("src/Integration/*.{cpp,h,mm}").map { |f| File.basename(f) }

# Collect resource files (XIB, etc.)
resource_files = Dir.glob("Resources/*.xib").map { |f| File.basename(f) }

# Generate UUIDs for all source files
file_uuids = {}
file_ref_uuids = {}

[core_files, ui_files, integration_files].flatten.each do |file|
  file_uuids[file] = generate_uuid
  file_ref_uuids[file] = generate_uuid
end

# Generate UUIDs for resource files
resource_files.each do |file|
  file_uuids[file] = generate_uuid
  file_ref_uuids[file] = generate_uuid
end

# Info.plist UUID
uuid_infoplist = generate_uuid

puts "Generating Xcode project structure..."
puts "  Version: #{COMPONENT_VERSION}"
puts "  Core files: #{core_files.join(', ')}"
puts "  UI files: #{ui_files.join(', ')}"
puts "  Integration files: #{integration_files.join(', ')}"
puts "  Resource files: #{resource_files.join(', ')}"

# Create the .xcodeproj bundle
FileUtils.mkdir_p("#{PROJECT_NAME}.xcodeproj")

# Generate project.pbxproj file
pbxproj_content = <<~PBXPROJ
// !$*UTF8*$!
{
\tarchiveVersion = 1;
\tclasses = {
\t};
\tobjectVersion = 56;
\tobjects = {

/* Begin PBXBuildFile section */
PBXPROJ

# Add build file entries for source files
[['Core', core_files], ['UI', ui_files], ['Integration', integration_files]].each do |group, files|
  files.each do |file|
    next if file.end_with?('.h')  # Don't compile headers
    pbxproj_content += "\t\t#{file_uuids[file]} /* #{file} in Sources */ = {isa = PBXBuildFile; fileRef = #{file_ref_uuids[file]} /* #{file} */; };\n"
  end
end

# Add XIB files as resources
resource_files.each do |file|
  pbxproj_content += "\t\t#{file_uuids[file]} /* #{file} in Resources */ = {isa = PBXBuildFile; fileRef = #{file_ref_uuids[file]} /* #{file} */; };\n"
end

# Add frameworks
pbxproj_content += "\t\t#{uuid_cocoa_framework} /* Cocoa.framework in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_cocoa_framework_ref} /* Cocoa.framework */; };\n"
pbxproj_content += "\t\t#{uuid_quartz_framework} /* QuartzCore.framework in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_quartz_framework_ref} /* QuartzCore.framework */; };\n"
pbxproj_content += "\t\t#{uuid_security_framework} /* Security.framework in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_security_framework_ref} /* Security.framework */; };\n"
pbxproj_content += "\t\t#{uuid_sqlite_lib} /* libsqlite3.tbd in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_sqlite_lib_ref} /* libsqlite3.tbd */; };\n"
pbxproj_content += "\t\t#{uuid_compression_lib} /* libcompression.tbd in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_compression_lib_ref} /* libcompression.tbd */; };\n"
pbxproj_content += "\t\t#{uuid_zlib} /* libz.tbd in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_zlib_ref} /* libz.tbd */; };\n"

# Add SDK libraries
pbxproj_content += "\t\t#{uuid_sdk_lib} /* libfoobar2000_SDK.a in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_sdk_lib_ref} /* libfoobar2000_SDK.a */; };\n"
pbxproj_content += "\t\t#{uuid_helpers_lib} /* libfoobar2000_SDK_helpers.a in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_helpers_lib_ref} /* libfoobar2000_SDK_helpers.a */; };\n"
pbxproj_content += "\t\t#{uuid_component_client_lib} /* libfoobar2000_component_client.a in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_component_client_lib_ref} /* libfoobar2000_component_client.a */; };\n"
pbxproj_content += "\t\t#{uuid_shared_lib} /* libshared.a in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_shared_lib_ref} /* libshared.a */; };\n"
pbxproj_content += "\t\t#{uuid_pfc_lib} /* libpfc.a in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_pfc_lib_ref} /* libpfc.a */; };\n"

pbxproj_content += <<~PBXPROJ
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
PBXPROJ

# Add file references for source files
[['Core', core_files], ['UI', ui_files], ['Integration', integration_files]].each do |group, files|
  files.each do |file|
    file_type = if file.end_with?('.h')
      'sourcecode.c.h'
    elsif file.end_with?('.mm')
      'sourcecode.cpp.objcpp'
    elsif file.end_with?('.cpp')
      'sourcecode.cpp.cpp'
    else
      'text'
    end

    pbxproj_content += "\t\t#{file_ref_uuids[file]} /* #{file} */ = {isa = PBXFileReference; lastKnownFileType = #{file_type}; path = #{file}; sourceTree = \"<group>\"; };\n"
  end
end

# Add XIB file references
resource_files.each do |file|
  pbxproj_content += "\t\t#{file_ref_uuids[file]} /* #{file} */ = {isa = PBXFileReference; lastKnownFileType = file.xib; path = #{file}; sourceTree = \"<group>\"; };\n"
end

# Add product reference
pbxproj_content += "\t\t#{uuid_product} /* #{PROJECT_NAME}.component */ = {isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = #{PROJECT_NAME}.component; sourceTree = BUILT_PRODUCTS_DIR; };\n"

# Add Info.plist reference
pbxproj_content += "\t\t#{uuid_infoplist} /* Info.plist */ = {isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = \"<group>\"; };\n"

# Add framework references
pbxproj_content += "\t\t#{uuid_cocoa_framework_ref} /* Cocoa.framework */ = {isa = PBXFileReference; lastKnownFileType = wrapper.framework; name = Cocoa.framework; path = System/Library/Frameworks/Cocoa.framework; sourceTree = SDKROOT; };\n"
pbxproj_content += "\t\t#{uuid_quartz_framework_ref} /* QuartzCore.framework */ = {isa = PBXFileReference; lastKnownFileType = wrapper.framework; name = QuartzCore.framework; path = System/Library/Frameworks/QuartzCore.framework; sourceTree = SDKROOT; };\n"
pbxproj_content += "\t\t#{uuid_security_framework_ref} /* Security.framework */ = {isa = PBXFileReference; lastKnownFileType = wrapper.framework; name = Security.framework; path = System/Library/Frameworks/Security.framework; sourceTree = SDKROOT; };\n"
pbxproj_content += "\t\t#{uuid_sqlite_lib_ref} /* libsqlite3.tbd */ = {isa = PBXFileReference; lastKnownFileType = \"sourcecode.text-based-dylib-definition\"; name = libsqlite3.tbd; path = usr/lib/libsqlite3.tbd; sourceTree = SDKROOT; };\n"
pbxproj_content += "\t\t#{uuid_compression_lib_ref} /* libcompression.tbd */ = {isa = PBXFileReference; lastKnownFileType = \"sourcecode.text-based-dylib-definition\"; name = libcompression.tbd; path = usr/lib/libcompression.tbd; sourceTree = SDKROOT; };\n"
pbxproj_content += "\t\t#{uuid_zlib_ref} /* libz.tbd */ = {isa = PBXFileReference; lastKnownFileType = \"sourcecode.text-based-dylib-definition\"; name = libz.tbd; path = usr/lib/libz.tbd; sourceTree = SDKROOT; };\n"

# Add SDK library references
pbxproj_content += "\t\t#{uuid_sdk_lib_ref} /* libfoobar2000_SDK.a */ = {isa = PBXFileReference; lastKnownFileType = archive.ar; name = libfoobar2000_SDK.a; path = \"#{SDK_PATH}/foobar2000/SDK/build/Release/libfoobar2000_SDK.a\"; sourceTree = \"<group>\"; };\n"
pbxproj_content += "\t\t#{uuid_helpers_lib_ref} /* libfoobar2000_SDK_helpers.a */ = {isa = PBXFileReference; lastKnownFileType = archive.ar; name = libfoobar2000_SDK_helpers.a; path = \"#{SDK_PATH}/foobar2000/helpers/build/Release/libfoobar2000_SDK_helpers.a\"; sourceTree = \"<group>\"; };\n"
pbxproj_content += "\t\t#{uuid_component_client_lib_ref} /* libfoobar2000_component_client.a */ = {isa = PBXFileReference; lastKnownFileType = archive.ar; name = libfoobar2000_component_client.a; path = \"#{SDK_PATH}/foobar2000/foobar2000_component_client/build/Release/libfoobar2000_component_client.a\"; sourceTree = \"<group>\"; };\n"
pbxproj_content += "\t\t#{uuid_shared_lib_ref} /* libshared.a */ = {isa = PBXFileReference; lastKnownFileType = archive.ar; name = libshared.a; path = \"#{SDK_PATH}/foobar2000/shared/build/Release/libshared.a\"; sourceTree = \"<group>\"; };\n"
pbxproj_content += "\t\t#{uuid_pfc_lib_ref} /* libpfc.a */ = {isa = PBXFileReference; lastKnownFileType = archive.ar; name = \"libpfc.a\"; path = \"#{SDK_PATH}/pfc/build/Release/libpfc.a\"; sourceTree = \"<group>\"; };\n"

pbxproj_content += <<~PBXPROJ
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
\t\t#{uuid_frameworks_build_phase} /* Frameworks */ = {
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t#{uuid_cocoa_framework} /* Cocoa.framework in Frameworks */,
\t\t\t\t#{uuid_quartz_framework} /* QuartzCore.framework in Frameworks */,
\t\t\t\t#{uuid_security_framework} /* Security.framework in Frameworks */,
\t\t\t\t#{uuid_sqlite_lib} /* libsqlite3.tbd in Frameworks */,
\t\t\t\t#{uuid_compression_lib} /* libcompression.tbd in Frameworks */,
\t\t\t\t#{uuid_zlib} /* libz.tbd in Frameworks */,
\t\t\t\t#{uuid_sdk_lib} /* libfoobar2000_SDK.a in Frameworks */,
\t\t\t\t#{uuid_helpers_lib} /* libfoobar2000_SDK_helpers.a in Frameworks */,
\t\t\t\t#{uuid_component_client_lib} /* libfoobar2000_component_client.a in Frameworks */,
\t\t\t\t#{uuid_shared_lib} /* libshared.a in Frameworks */,
\t\t\t\t#{uuid_pfc_lib} /* libpfc.a in Frameworks */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
\t\t#{uuid_project} = {
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t#{uuid_src_group} /* src */,
\t\t\t\t#{uuid_resources_group} /* Resources */,
\t\t\t\t#{uuid_frameworks_group} /* Frameworks */,
\t\t\t\t#{uuid_products_group} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t};
\t\t#{uuid_src_group} /* src */ = {
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t#{uuid_core_group} /* Core */,
\t\t\t\t#{uuid_ui_group} /* UI */,
\t\t\t\t#{uuid_integration_group} /* Integration */,
\t\t\t);
\t\t\tpath = src;
\t\t\tsourceTree = "<group>";
\t\t};
\t\t#{uuid_core_group} /* Core */ = {
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
PBXPROJ

core_files.each do |file|
  pbxproj_content += "\t\t\t\t#{file_ref_uuids[file]} /* #{file} */,\n"
end

pbxproj_content += <<~PBXPROJ
\t\t\t);
\t\t\tpath = Core;
\t\t\tsourceTree = "<group>";
\t\t};
\t\t#{uuid_ui_group} /* UI */ = {
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
PBXPROJ

ui_files.each do |file|
  pbxproj_content += "\t\t\t\t#{file_ref_uuids[file]} /* #{file} */,\n"
end

pbxproj_content += <<~PBXPROJ
\t\t\t);
\t\t\tpath = UI;
\t\t\tsourceTree = "<group>";
\t\t};
\t\t#{uuid_integration_group} /* Integration */ = {
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
PBXPROJ

integration_files.each do |file|
  pbxproj_content += "\t\t\t\t#{file_ref_uuids[file]} /* #{file} */,\n"
end

pbxproj_content += <<~PBXPROJ
\t\t\t);
\t\t\tpath = Integration;
\t\t\tsourceTree = "<group>";
\t\t};
\t\t#{uuid_resources_group} /* Resources */ = {
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t#{uuid_infoplist} /* Info.plist */,
PBXPROJ

resource_files.each do |file|
  pbxproj_content += "\t\t\t\t#{file_ref_uuids[file]} /* #{file} */,\n"
end

pbxproj_content += <<~PBXPROJ
\t\t\t);
\t\t\tpath = Resources;
\t\t\tsourceTree = "<group>";
\t\t};
\t\t#{uuid_frameworks_group} /* Frameworks */ = {
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t#{uuid_cocoa_framework_ref} /* Cocoa.framework */,
\t\t\t\t#{uuid_quartz_framework_ref} /* QuartzCore.framework */,
\t\t\t\t#{uuid_security_framework_ref} /* Security.framework */,
\t\t\t\t#{uuid_sqlite_lib_ref} /* libsqlite3.tbd */,
\t\t\t\t#{uuid_compression_lib_ref} /* libcompression.tbd */,
\t\t\t\t#{uuid_zlib_ref} /* libz.tbd */,
\t\t\t\t#{uuid_sdk_lib_ref} /* libfoobar2000_SDK.a */,
\t\t\t\t#{uuid_helpers_lib_ref} /* libfoobar2000_SDK_helpers.a */,
\t\t\t\t#{uuid_component_client_lib_ref} /* libfoobar2000_component_client.a */,
\t\t\t\t#{uuid_shared_lib_ref} /* libshared.a */,
\t\t\t\t#{uuid_pfc_lib_ref} /* libpfc.a */,
\t\t\t);
\t\t\tname = Frameworks;
\t\t\tsourceTree = "<group>";
\t\t};
\t\t#{uuid_products_group} /* Products */ = {
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t#{uuid_product} /* #{PROJECT_NAME}.component */,
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
\t\t#{uuid_native_target} /* #{PROJECT_NAME} */ = {
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = #{uuid_build_config_list_target} /* Build configuration list for PBXNativeTarget "#{PROJECT_NAME}" */;
\t\t\tbuildPhases = (
\t\t\t\t#{uuid_sources_build_phase} /* Sources */,
\t\t\t\t#{uuid_frameworks_build_phase} /* Frameworks */,
\t\t\t\t#{uuid_resources_build_phase} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = #{PROJECT_NAME};
\t\t\tproductName = #{PROJECT_NAME};
\t\t\tproductReference = #{uuid_product} /* #{PROJECT_NAME}.component */;
\t\t\tproductType = "com.apple.product-type.bundle";
\t\t};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t#{uuid_target} /* Project object */ = {
\t\t\tisa = PBXProject;
\t\t\tattributes = {
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastUpgradeCheck = 1500;
\t\t\t\tTargetAttributes = {
\t\t\t\t\t#{uuid_native_target} = {
\t\t\t\t\t\tCreatedOnToolsVersion = 15.0;
\t\t\t\t\t};
\t\t\t\t};
\t\t\t};
\t\t\tbuildConfigurationList = #{uuid_build_config_list_project} /* Build configuration list for PBXProject "#{PROJECT_NAME}" */;
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = en;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = #{uuid_project};
\t\t\tproductRefGroup = #{uuid_products_group} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t#{uuid_native_target} /* #{PROJECT_NAME} */,
\t\t\t);
\t\t};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
\t\t#{uuid_resources_build_phase} /* Resources */ = {
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
PBXPROJ

# Add XIB files to resources
resource_files.each do |file|
  pbxproj_content += "\t\t\t\t#{file_uuids[file]} /* #{file} in Resources */,\n"
end

pbxproj_content += <<~PBXPROJ
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
\t\t#{uuid_sources_build_phase} /* Sources */ = {
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
PBXPROJ

# Add all source files (not headers) to sources build phase
[['Core', core_files], ['UI', ui_files], ['Integration', integration_files]].each do |group, files|
  files.each do |file|
    next if file.end_with?('.h')
    pbxproj_content += "\t\t\t\t#{file_uuids[file]} /* #{file} in Sources */,\n"
  end
end

pbxproj_content += <<~PBXPROJ
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
\t\t#{uuid_debug_config_project} /* Debug */ = {
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {
\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ANALYZER_NONNULL = YES;
\t\t\t\tCLANG_CXX_LANGUAGE_STANDARD = "gnu++20";
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tCLANG_WARN_BLOCK_CAPTURE_AUTORELEASING = YES;
\t\t\t\tCLANG_WARN_BOOL_CONVERSION = YES;
\t\t\t\tCLANG_WARN_COMMA = YES;
\t\t\t\tCLANG_WARN_CONSTANT_CONVERSION = YES;
\t\t\t\tCLANG_WARN_DEPRECATED_OBJC_IMPLEMENTATIONS = YES;
\t\t\t\tCLANG_WARN_DIRECT_OBJC_ISA_USAGE = YES_ERROR;
\t\t\t\tCLANG_WARN_EMPTY_BODY = YES;
\t\t\t\tCLANG_WARN_ENUM_CONVERSION = YES;
\t\t\t\tCLANG_WARN_INT_CONVERSION = YES;
\t\t\t\tCLANG_WARN_NON_LITERAL_NULL_CONVERSION = YES;
\t\t\t\tCLANG_WARN_OBJC_LITERAL_CONVERSION = YES;
\t\t\t\tCLANG_WARN_QUOTED_INCLUDE_IN_FRAMEWORK_HEADER = YES;
\t\t\t\tCLANG_WARN_RANGE_LOOP_ANALYSIS = YES;
\t\t\t\tCLANG_WARN_SUSPICIOUS_MOVE = YES;
\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;
\t\t\t\tENABLE_STRICT_OBJC_MSGSEND = YES;
\t\t\t\tENABLE_TESTABILITY = YES;
\t\t\t\tGCC_C_LANGUAGE_STANDARD = gnu11;
\t\t\t\tGCC_DYNAMIC_NO_PIC = NO;
\t\t\t\tGCC_NO_COMMON_BLOCKS = YES;
\t\t\t\tGCC_OPTIMIZATION_LEVEL = 0;
\t\t\t\tGCC_PREPROCESSOR_DEFINITIONS = (
\t\t\t\t\t"DEBUG=1",
\t\t\t\t\t"$(inherited)",
\t\t\t\t);
\t\t\t\tGCC_WARN_64_TO_32_BIT_CONVERSION = YES;
\t\t\t\tGCC_WARN_ABOUT_RETURN_TYPE = YES_ERROR;
\t\t\t\tGCC_WARN_UNINITIALIZED_AUTOS = YES_AGGRESSIVE;
\t\t\t\tGCC_WARN_UNUSED_FUNCTION = YES;
\t\t\t\tGCC_WARN_UNUSED_VARIABLE = YES;
\t\t\t\tMACOSX_DEPLOYMENT_TARGET = 12.0;
\t\t\t\tMTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;
\t\t\t\tONLY_ACTIVE_ARCH = YES;
\t\t\t\tSDKROOT = macosx;
\t\t\t};
\t\t\tname = Debug;
\t\t};
\t\t#{uuid_release_config_project} /* Release */ = {
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {
\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ANALYZER_NONNULL = YES;
\t\t\t\tCLANG_CXX_LANGUAGE_STANDARD = "gnu++20";
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tCLANG_WARN_BLOCK_CAPTURE_AUTORELEASING = YES;
\t\t\t\tCLANG_WARN_BOOL_CONVERSION = YES;
\t\t\t\tCLANG_WARN_COMMA = YES;
\t\t\t\tCLANG_WARN_CONSTANT_CONVERSION = YES;
\t\t\t\tCLANG_WARN_DEPRECATED_OBJC_IMPLEMENTATIONS = YES;
\t\t\t\tCLANG_WARN_DIRECT_OBJC_ISA_USAGE = YES_ERROR;
\t\t\t\tCLANG_WARN_EMPTY_BODY = YES;
\t\t\t\tCLANG_WARN_ENUM_CONVERSION = YES;
\t\t\t\tCLANG_WARN_INT_CONVERSION = YES;
\t\t\t\tCLANG_WARN_NON_LITERAL_NULL_CONVERSION = YES;
\t\t\t\tCLANG_WARN_OBJC_LITERAL_CONVERSION = YES;
\t\t\t\tCLANG_WARN_QUOTED_INCLUDE_IN_FRAMEWORK_HEADER = YES;
\t\t\t\tCLANG_WARN_RANGE_LOOP_ANALYSIS = YES;
\t\t\t\tCLANG_WARN_SUSPICIOUS_MOVE = YES;
\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tDEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
\t\t\t\tENABLE_NS_ASSERTIONS = NO;
\t\t\t\tENABLE_STRICT_OBJC_MSGSEND = YES;
\t\t\t\tGCC_C_LANGUAGE_STANDARD = gnu11;
\t\t\t\tGCC_NO_COMMON_BLOCKS = YES;
\t\t\t\tGCC_WARN_64_TO_32_BIT_CONVERSION = YES;
\t\t\t\tGCC_WARN_ABOUT_RETURN_TYPE = YES_ERROR;
\t\t\t\tGCC_WARN_UNINITIALIZED_AUTOS = YES_AGGRESSIVE;
\t\t\t\tGCC_WARN_UNUSED_FUNCTION = YES;
\t\t\t\tGCC_WARN_UNUSED_VARIABLE = YES;
\t\t\t\tMACOSX_DEPLOYMENT_TARGET = 12.0;
\t\t\t\tMTL_ENABLE_DEBUG_INFO = NO;
\t\t\t\tSDKROOT = macosx;
\t\t\t};
\t\t\tname = Release;
\t\t};
\t\t#{uuid_debug_config_target} /* Debug */ = {
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tCOMBINE_HIDPI_IMAGES = YES;
\t\t\t\tCURRENT_PROJECT_VERSION = #{BUILD_NUMBER};
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = Resources/Info.plist;
\t\t\t\tINFOPLIST_KEY_NSHumanReadableCopyright = "";
\t\t\t\tINFOPLIST_KEY_NSPrincipalClass = "";
\t\t\t\tINSTALL_PATH = "$(LOCAL_LIBRARY_DIR)/Bundles";
\t\t\t\tMARKETING_VERSION = #{COMPONENT_VERSION};
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = #{BUNDLE_ID};
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSKIP_INSTALL = YES;
\t\t\t\tWRAPPER_EXTENSION = component;
\t\t\t\tGCC_PREFIX_HEADER = src/Prefix.pch;
\t\t\t\tGCC_PRECOMPILE_PREFIX_HEADER = YES;
\t\t\t\tHEADER_SEARCH_PATHS = (
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}",
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000",
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}/pfc",
\t\t\t\t);
\t\t\t\tLIBRARY_SEARCH_PATHS = (
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/SDK/build/Release",
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/helpers/build/Release",
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/foobar2000_component_client/build/Release",
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/shared/build/Release",
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}/pfc/build/Release",
\t\t\t\t);
\t\t\t};
\t\t\tname = Debug;
\t\t};
\t\t#{uuid_release_config_target} /* Release */ = {
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tCOMBINE_HIDPI_IMAGES = YES;
\t\t\t\tCURRENT_PROJECT_VERSION = #{BUILD_NUMBER};
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = Resources/Info.plist;
\t\t\t\tINFOPLIST_KEY_NSHumanReadableCopyright = "";
\t\t\t\tINFOPLIST_KEY_NSPrincipalClass = "";
\t\t\t\tINSTALL_PATH = "$(LOCAL_LIBRARY_DIR)/Bundles";
\t\t\t\tMARKETING_VERSION = #{COMPONENT_VERSION};
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = #{BUNDLE_ID};
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSKIP_INSTALL = YES;
\t\t\t\tWRAPPER_EXTENSION = component;
\t\t\t\tGCC_PREFIX_HEADER = src/Prefix.pch;
\t\t\t\tGCC_PRECOMPILE_PREFIX_HEADER = YES;
\t\t\t\tHEADER_SEARCH_PATHS = (
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}",
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000",
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}/pfc",
\t\t\t\t);
\t\t\t\tLIBRARY_SEARCH_PATHS = (
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/SDK/build/Release",
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/helpers/build/Release",
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/foobar2000_component_client/build/Release",
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/shared/build/Release",
\t\t\t\t\t"$(PROJECT_DIR)/#{SDK_PATH}/pfc/build/Release",
\t\t\t\t);
\t\t\t};
\t\t\tname = Release;
\t\t};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
\t\t#{uuid_build_config_list_project} /* Build configuration list for PBXProject "#{PROJECT_NAME}" */ = {
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t#{uuid_debug_config_project} /* Debug */,
\t\t\t\t#{uuid_release_config_project} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t};
\t\t#{uuid_build_config_list_target} /* Build configuration list for PBXNativeTarget "#{PROJECT_NAME}" */ = {
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t#{uuid_debug_config_target} /* Debug */,
\t\t\t\t#{uuid_release_config_target} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t};
/* End XCConfigurationList section */
\t};
\trootObject = #{uuid_target} /* Project object */;
}
PBXPROJ

# Write the project file
File.write("#{PROJECT_NAME}.xcodeproj/project.pbxproj", pbxproj_content)

puts ""
puts "Xcode project generated successfully!"
puts "   Project: #{PROJECT_NAME}.xcodeproj"
puts "   Target: #{PROJECT_NAME}"
puts "   Product: #{PROJECT_NAME}.component"
