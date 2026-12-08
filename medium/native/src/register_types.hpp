#pragma once

#include <godot_cpp/core/binder_common.hpp>

namespace godot {

class MediumSolver;

void register_medium_types(ModuleInitializationLevel p_level);
void unregister_medium_types(ModuleInitializationLevel p_level);

} // namespace godot
