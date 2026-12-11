#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <godot_cpp/variant/vector2.hpp>

#include <vector>

namespace godot {

// 2D surface-liquid concentration mask: one heightfield grid per
// registered floor volume, four independent additive channels
// (0 fuel, 1 water, 2 blood, 3 generic/mud/char). Diffusion is a
// neighbour-exchange blur; evaporation is per-channel exponential
// decay. Concentrations are abstract units (shader/gameplay thresholds
// are tuned against them, not physical litres).
class SurfaceLiquidSolver : public RefCounted {
	GDCLASS(SurfaceLiquidSolver, RefCounted)

public:
	SurfaceLiquidSolver();

	int create_volume(const Vector3 &p_min_corner, const Vector3 &p_size, float p_cell_size);
	int volume_at(const Vector3 &p_pos) const;
	int volume_width(int p_volume) const;
	int volume_height(int p_volume) const;
	void splat(int p_volume, const Vector3 &p_pos, int p_channel, float p_amount, float p_radius);
	double sample(int p_volume, const Vector3 &p_pos, int p_channel) const;
	double sample_at(const Vector3 &p_pos, int p_channel) const;
	void tick(double p_dt, const PackedFloat32Array &p_evap_rates, double p_diffusion);
	PackedByteArray get_texture_bytes(int p_volume, float p_scale) const;
	void restore_quantized(int p_volume, const PackedByteArray &p_bytes, float p_scale);

protected:
	static void _bind_methods();

private:
	struct Volume {
		float min_x = 0.0f;
		float min_z = 0.0f;
		float size_x = 0.0f;
		float size_z = 0.0f;
		float cell = 0.05f;
		int w = 0;
		int h = 0;
		std::vector<float> cells; // w*h*4, channel interleaved
		std::vector<float> next_cells; // ping-pong diffusion scratch, sized like cells
		bool active = false; // false while the grid is (near-)empty: tick skips it
	};

	std::vector<Volume> _volumes;

	const Volume *_find_volume(int p_volume) const;
	Volume *_find_volume_mut(int p_volume);
};

} // namespace godot
