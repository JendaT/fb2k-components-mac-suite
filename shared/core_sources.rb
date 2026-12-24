# Adds the shared C++ core to a component's Xcode project. See docs/cpp-core/PLAN.md, section 2.
#
# Usage, where generate_xcode_project.rb writes the project:
#   require_relative '../../../shared/core_sources'
#   File.write(path, CoreSources.add_to(pbxproj_content, "vectorscope"))
#
# From a build script, to find out whether a project made earlier still fits (exit status 1 if not):
#   ruby shared/core_sources.rb <component> <project.pbxproj>
#
# Every project gets core/ and shared/mac on its header search paths. The sources are added once the component has
# core/<component>/CMakeLists.txt: the .cpp of core/common, core/fb2k, the component's folder with its fb2k and
# third_party, the .cpp and .mm of shared/mac, and core/common/sqlite or gzip if that CMakeLists.txt names jl_sqlite
# or jl_gzip. They are compiled like the rest of the target, prefix header included. Headers stay out of the project:
# Xcode's header map would find Json.h without its folder.

require 'securerandom'

module CoreSources
  ROOT = File.expand_path('..', __dir__)

  # Playback Controls has no prefix header and defines this in src/fb2k_sdk.h, which core/ can't include. The macro
  # changes the layout of SDK classes, so every file of a component has to agree on it.
  DEFINITIONS = { "playback_controls" => ["FOOBAR2000_HAVE_CFG_VAR_LEGACY=1"] }

  def self.active?(component)
    folder = File.join(ROOT, "core", component)
    return true if File.file?(File.join(folder, "CMakeLists.txt"))
    stray = Dir.glob("**/*", base: folder).find { |f| File.file?(File.join(folder, f)) && f != "services.txt" }
    abort "ERROR: core/#{component}/#{stray} is in no build: core/#{component}/CMakeLists.txt is missing" if stray
    false
  end

  # Relative to the repository.
  def self.sources(component)
    return [] unless active?(component)
    own = "core/#{component}"
    lists = File.read(File.join(ROOT, own, "CMakeLists.txt")).gsub(/#.*/, '')
    patterns = ["core/common/*.cpp", "core/fb2k/*.cpp", "#{own}/*.cpp", "#{own}/fb2k/*.cpp",
                "#{own}/third_party/**/*.{cpp,c}", "shared/mac/*.{cpp,mm}"]
    %w[sqlite gzip].each { |lib| patterns << "core/common/#{lib}/*.cpp" if lists =~ /\bjl_#{lib}\b/ }
    patterns.flat_map { |p| Dir.glob(p, base: ROOT).sort }
  end

  def self.add_to(project, component)
    folder = File.join(ROOT, "core")
    raise "core_sources: #{folder} is missing" unless File.directory?(folder)
    project = add_settings(project, component)
    project = add_files(project, sources(component))
    check_names(project)
    project
  end

  # What the project lacks of core. A build without a source can succeed: a file that only registers a service leaves
  # no unresolved symbol.
  def self.missing(project, component)
    lacks = sources(component).reject { |f| project.include?(%(path = "../../#{f}";)) }
    lacks << "JL_OBJC_PREFIX" if active?(component) && !project.include?("JL_OBJC_PREFIX=")
    lacks
  end

  def self.add_settings(project, component)
    paths = ["../../core", "../../shared/mac"]
    paths << "../../core/#{component}/third_party" if File.directory?(File.join(ROOT, "core", component, "third_party"))
    definitions = DEFINITIONS.fetch(component, []).dup
    definitions << "JL_OBJC_PREFIX=foo_jl_#{component}" if active?(component)

    count = 0
    project = project.gsub(/^(\s*)HEADER_SEARCH_PATHS = \(\n(.*?)^\1\);\n/m) do
      count += 1
      indent, body = $1, $2
      text = "#{indent}HEADER_SEARCH_PATHS = (\n#{body}"
      paths.each { |p| text += "#{indent}\t\"$(PROJECT_DIR)/#{p}\",\n" }
      text += "#{indent});\n"
      unless definitions.empty?
        text += "#{indent}GCC_PREPROCESSOR_DEFINITIONS = (\n#{indent}\t\"$(inherited)\",\n"
        definitions.each { |d| text += "#{indent}\t\"#{d}\",\n" }
        text += "#{indent});\n"
      end
      text
    end
    raise "core_sources: expected HEADER_SEARCH_PATHS in 2 configurations, found #{count}" unless count == 2
    project
  end

  def self.add_files(project, files)
    return project if files.empty?
    types = { ".cpp" => "sourcecode.cpp.cpp", ".mm" => "sourcecode.cpp.objcpp", ".c" => "sourcecode.c.c" }
    group = uuid
    build = references = children = phase = ""
    files.each do |path|
      name = File.basename(path)
      file, reference = uuid, uuid
      build += "\t\t#{file} /* #{name} in Sources */ = {isa = PBXBuildFile; fileRef = #{reference} /* #{name} */; };\n"
      references += "\t\t#{reference} /* #{name} */ = {isa = PBXFileReference; lastKnownFileType = #{types.fetch(File.extname(name))}; name = \"#{name}\"; path = \"../../#{path}\"; sourceTree = SOURCE_ROOT; };\n"
      children += "\t\t\t\t#{reference} /* #{name} */,\n"
      phase += "\t\t\t\t#{file} /* #{name} in Sources */,\n"
    end
    main = project[/mainGroup = (\w+)/, 1]
    insert(project, /^\/\* End PBXBuildFile section \*\/\n/, build, :before)
      .then { |p| insert(p, /^\/\* End PBXFileReference section \*\/\n/, references, :before) }
      .then { |p| insert(p, /^\/\* End PBXGroup section \*\/\n/, "\t\t#{group} /* core */ = {\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n#{children}\t\t\t);\n\t\t\tname = core;\n\t\t\tsourceTree = \"<group>\";\n\t\t};\n", :before) }
      .then { |p| insert(p, /^\s*#{main}[^\n]* = \{\n\s*isa = PBXGroup;\n\s*children = \(\n/, "\t\t\t\t#{group} /* core */,\n", :after) }
      .then { |p| insert(p, /isa = PBXSourcesBuildPhase;.*?files = \(\n/m, phase, :after) }
  end

  # The generators key files by name, so of two with one name the project would compile one twice.
  def self.check_names(project)
    names = project.scan(/\/\* (\S+\.(?:cpp|mm|c|m)) in Sources \*\/ = \{isa = PBXBuildFile/).flatten
    twice = names.tally.select { |_, n| n > 1 }.keys
    return if twice.empty?
    abort "ERROR: two source files of one component have the same name: #{twice.join(', ')}"
  end

  def self.insert(project, pattern, text, where)
    raise "core_sources: no place in the project for #{pattern.inspect}" unless project =~ pattern
    project.sub(pattern) { |found| where == :before ? text + found : found + text }
  end

  def self.uuid
    SecureRandom.hex(12).upcase
  end
end

if __FILE__ == $PROGRAM_NAME
  abort "Usage: core_sources.rb <component> <project.pbxproj>" unless ARGV.size == 2
  missing = CoreSources.missing(File.read(ARGV[1]), ARGV[0])
  abort "ERROR: the Xcode project lacks #{missing.join(', ')}: build with --regenerate" unless missing.empty?
end
