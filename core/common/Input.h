#pragma once
#include "common/Geometry.h"
JL_BEGIN
enum Modifier : unsigned { ModShift = 1, ModPrimary = 2, ModAlt = 4, ModMacControl = 8 };   // Primary: Cmd on Mac, Ctrl on Windows
enum class Key { None, Up, Down, Left, Right, PageUp, PageDown, Home, End, Return, Escape, Tab, Space, Delete, Backspace, F2, Character };
struct KeyInput { Key key = Key::None; std::string text; unsigned modifiers = 0; bool repeat = false; };
struct PointerInput { Point at; unsigned modifiers = 0; int clicks = 1; bool secondary = false; };
struct WheelInput { double dx = 0, dy = 0; bool precise = false, momentum = false; unsigned modifiers = 0; };
enum class Cursor { Arrow, ResizeColumn, Hand, Text, Grab, Grabbing, ResizeBottomLeft, ResizeBottomRight };

struct MenuItem { enum class Kind { Command, Separator, Submenu, Heading } kind = Kind::Command; int id = 0; std::string title; bool enabled = true, checked = false, mixed = false; std::vector<MenuItem> children; int indent = 0; };
struct DropFormat { std::string name; Bytes data; };               // the entities in shared/jl_pasteboard.h, same keys on both platforms
struct Prompt { std::string title, message; std::vector<std::string> buttons; int cancel = -1; bool warning = false; };
struct Prompts { virtual ~Prompts() = default; virtual void ask(Prompt p, std::function<void(int button)> onMain) = 0; };
JL_END
