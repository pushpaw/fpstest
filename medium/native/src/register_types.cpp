#include "register_types.hpp"
#include "medium_solver.hpp"
#include "surface_liquid_solver.hpp"

#include <godot_cpp/core/class_db.hpp>
#include <gdextension_interface.h>
#include <godot_cpp/godot.hpp>

namespace godot {

void register_medium_types(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	ClassDB::register_class<MediumSolver>();
	ClassDB::register_class<SurfaceLiquidSolver>();
}

void unregister_medium_types(ModuleInitializationLevel p_level) {
}

} // namespace godot

extern "C" {

// Initialization.
GDExtensionBool GDE_EXPORT medium_library_init(
		GDExtensionInterfaceGetProcAddress p_get_proc_address,
		GDExtensionClassLibraryPtr p_library,
		GDExtensionInitialization *r_initialization) {
	godot::GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);
	init_obj.register_initializer(godot::register_medium_types);
	init_obj.register_terminator(godot::unregister_medium_types);
	init_obj.set_minimum_library_initialization_level(godot::MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}

} // extern "C"
