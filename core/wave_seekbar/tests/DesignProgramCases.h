//
//  DesignProgramCases.h
//  foo_wave_seekbar_mac
//
//  Descriptions of designs that are damaged or at a limit. What version 2.3.0
//  said of each is at the end of fixtures/design-programs.txt.
//

#pragma once

namespace designprograms {

// `$` stands for a last pass that draws to the screen
#define JL_WITH_PASSES(passes) R"({"textures":[{"name":"a"},{"name":"p","pingpong":true},{"name":"m","mip":true}],"buffers":[{"name":"b","count":4,"stride":4},{"name":"one","count":1,"stride":4}],"passes":[)" passes "]}"

inline const char *const kCases[] = {
    "", "[]", "{}", R"({"passes":[]})", R"({"passes":7})", R"({"nativeResolution":1,"passes":[$]})", R"({"nativeResolution":true,"passes":[$]})",
    R"({"nativeResolution":null,"passes":[$]})",
    R"({"textures":[7],"passes":[$]})", R"({"textures":[{"name":"x","format":"rgb8"}],"passes":[$]})", R"({"textures":[{"name":"x","format":3}],"passes":[$]})",
    R"({"textures":[{"name":"x","size":[4]}],"passes":[$]})", R"({"textures":[{"name":"x","size":[4,"5"]}],"passes":[$]})",
    R"({"textures":[{"name":"x","size":[0,5]}],"passes":[$]})", R"({"textures":[{"name":"x","size":[16384,1.5]}],"passes":[$]})",
    R"({"textures":[{"name":"x","size":[16385,1]}],"passes":[$]})", R"({"textures":[{"name":"x","scale":[1.5,1]}],"passes":[$]})",
    R"({"textures":[{"name":"x","scale":[0.5,0.25],"min":[0,9000],"pingpong":1,"mip":true,"format":"r32u"}],"passes":[$]})",
    R"({"textures":[{"name":"x","scale":[0.5,0.25],"min":[7]}],"passes":[$]})", R"({"textures":[{"name":"x","scale":7,"min":{}}],"passes":[$]})",
    R"({"textures":[{"name":"x","scale":[0.5,0.25],"min":[-1,2.9]}],"passes":[$]})",
    R"({"buffers":[{"name":"","count":1,"stride":1}],"passes":[$]})", R"({"buffers":[{"name":"b","count":0,"stride":1}],"passes":[$]})",
    R"({"buffers":[{"name":"b","count":67108864,"stride":1}],"passes":[$]})", R"({"buffers":[{"name":"b","count":67108864,"stride":2}],"passes":[$]})",
    R"({"buffers":[{"name":"b","count":2.9,"stride":true}],"passes":[$]})", R"({"buffers":[{"name":"b","count":-4,"stride":1}],"passes":[$]})",
    JL_WITH_PASSES("7,$"), JL_WITH_PASSES(R"({"type":"blur"},$)"), JL_WITH_PASSES(R"({"type":"compute","fn":"k"})"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","settles":0},$)"), JL_WITH_PASSES(R"({"type":"compute","fn":"k","settles":601},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","settles":2.5},$)"), JL_WITH_PASSES(R"({"type":"compute","fn":"k","settles":true},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","settles":null},$)"), JL_WITH_PASSES(R"({"type":"compute","fn":"k","settles":600},$)"),
    JL_WITH_PASSES(R"({"type":"mipmaps","tex":"a"},$)"), JL_WITH_PASSES(R"({"type":"mipmaps","tex":"m"},$)"), JL_WITH_PASSES(R"({"type":"mipmaps"},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","tex":["none"]},$)"), JL_WITH_PASSES(R"({"type":"compute","fn":"k","tex":["a.next"]},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","tex":["p","p.next","p.next",".next"]},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","tex":["p","p.next","p.next"]},$)"), JL_WITH_PASSES(R"({"type":"compute","fn":"k","tex":[5]},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","buf":["c"]},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","tex":["a","a","a","a","a","a","a","a","a","a","a","a","a","a","a","a","a"]},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","repeat":0},$)"), JL_WITH_PASSES(R"({"type":"compute","fn":"k","repeat":2.9},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","repeat":100},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","threads":[]},$)"), JL_WITH_PASSES(R"({"type":"compute","fn":"k","threads":[0]},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","threads":[16777217]},$)"), JL_WITH_PASSES(R"({"type":"compute","fn":"k","threads":[3,65537]},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","threads":[3,"4"]},$)"), JL_WITH_PASSES(R"({"type":"compute","fn":"k","threads":[3.7]},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","threads":[-1]},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","threads":"tex:p.next"},$)"), JL_WITH_PASSES(R"({"type":"compute","fn":"k","threads":"tex:none"},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","threads":"buffer:one"},$)"), JL_WITH_PASSES(R"({"type":"compute","fn":"k","threads":"many"},$)"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","threads":7},$)"), JL_WITH_PASSES(R"({"type":"compute","fn":"k","counts":"b"},$)"),
    JL_WITH_PASSES(R"({"type":"fragment","fn":"f","target":"a","blend":"add","clear":true},$)"),
    JL_WITH_PASSES(R"({"type":"fragment","fn":"f"},$)"), JL_WITH_PASSES(R"({"type":"fragment","fn":"f","target":"p.next","blend":"premul"},$)"),
    JL_WITH_PASSES(R"({"type":"fragment","fn":"f","target":"screen","settles":2},$)"), JL_WITH_PASSES(R"({"type":"fragment","fn":"f","target":"a","blend":"screen"},$)"),
    JL_WITH_PASSES(R"({"type":"fragment","fn":"f","target":"a","blend":4,"depth":false},$)"), JL_WITH_PASSES(R"({"type":"fragment","fn":"f","target":"a","depth":true},$)"),
    JL_WITH_PASSES(R"($,{"type":"fragment","fn":"f","target":"a"})"),
    JL_WITH_PASSES(R"({"type":"draw","vs":"v","fs":"f","target":"screen","blend":"alpha","prim":"point","count":100,"instances":2.5})"),
    JL_WITH_PASSES(R"({"type":"draw","vs":"v","fs":"f","target":"screen","prim":"quad"})"), JL_WITH_PASSES(R"({"type":"draw","vs":"v","fs":"f","target":"screen","count":0})"),
    JL_WITH_PASSES(R"({"type":"draw","vs":"v","fs":"f","target":"screen","instances":10000001})"),
    JL_WITH_PASSES(R"({"type":"draw","vs":"v","fs":"f","target":"screen","counts":"b"})"), JL_WITH_PASSES(R"({"type":"draw","vs":"v","fs":"f","target":"screen","counts":"c"})"),
    JL_WITH_PASSES(R"({"type":"draw","vs":"v","fs":"f","target":"screen","counts":"one"})"), JL_WITH_PASSES(R"({"type":"draw","vs":"v","fs":"f","target":"screen","counts":null})"),
    JL_WITH_PASSES(R"({"type":"compute","fn":"k","buf":["b"]},{"type":"compute","fn":"k","buf":["one"]},{"type":"draw","vs":"v","fs":"f","target":"a","counts":"b"},{"type":"draw","vs":"v","fs":"f","target":"screen","prim":"triangleStrip","counts":"b"})"),
};

}  // namespace designprograms
