#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/aabb.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

namespace godot {

struct IVec {
	int x = 0;
	int y = 0;
	int z = 0;
	bool operator==(const IVec &o) const { return x == o.x && y == o.y && z == o.z; }
	IVec operator+(const IVec &o) const { return IVec{x + o.x, y + o.y, z + o.z}; }
	IVec operator-(const IVec &o) const { return IVec{x - o.x, y - o.y, z - o.z}; }
	IVec operator*(int s) const { return IVec{x * s, y * s, z * s}; }
};

class MediumSolver : public RefCounted {
	GDCLASS(MediumSolver, RefCounted)

public:
	MediumSolver();
	~MediumSolver();

	void register_material(const String &p_id, double p_extinction, double p_buoyancy, double p_decay, double p_diffusion, bool p_particle_transport);
	void set_blockers(const Array &p_blockers, const Array &p_waters, const Array &p_doors);
	void set_wind_zones(const Array &p_zones);
	void clear_chunks();
	void tick(double p_dt, const Array &p_injections, const Vector3 &p_wind, int64_t p_chunks_per_tick);
	double sample_gas(const Vector3 &p_pos, const String &p_material);
	double sample_heat(const Vector3 &p_pos);
	Vector3 sample_velocity(const Vector3 &p_pos);
	bool is_solid_at(const Vector3 &p_pos);
	double sample_visible_density(const Vector3 &p_pos);
	double integrate_optical_depth(const Vector3 &p_from, const Vector3 &p_to);
	Dictionary get_debug_stats();
	Array serialize_chunks();
	void apply_chunks(const Array &p_chunks);
	Array get_volume_texture_data(const Vector3 &p_box_min, const Vector3 &p_box_size, int64_t p_resolution);
	void set_sun_direction(const Vector3 &p_dir);
	void set_volume_omnis(const PackedVector3Array &p_pos, const PackedVector3Array &p_color, const PackedFloat32Array &p_range);
	void add_fuel(const Vector3 &p_pos, double p_amount, double p_radius);
	void ignite_at(const Vector3 &p_pos, double p_radius, double p_strength);
	Array get_active_fires();

protected:
	static void _bind_methods();

private:
	struct WindZone {
		AABB bounds;
		float mult = 1.0f;
		double angle = 0.0;
		int64_t priority = 0;
	};

	struct MaterialParams {
		double extinction = 0.0;
		double buoyancy = 0.0;
		double decay = 0.05;
		double diffusion = 1.0;
		bool particle_transport = false;
	};

	struct Particle {
		Vector3 pos;
		Vector3 vel;
		std::string material;
		float weight = 0.0f;
		float age = 0.0f;
	};

	struct Chunk {
		IVec coord;
		std::unordered_map<std::string, std::vector<float>> cells;
		std::vector<float> heat;
		std::vector<float> vel_x;
		std::vector<float> vel_y;
		std::vector<float> vel_z;
		std::vector<uint8_t> solid;
		// Ground/object fuel field: fuel amount + burn intensity per
		// cell, simulated inside the chunk tick (spread/consume/smoke/
		// heat injection all native-side; no per-flame nodes).
		std::vector<float> fuel;
		std::vector<float> burn;
		std::vector<float> fuel_next;
		std::vector<float> burn_next;
		bool has_fire = false;
		int fire_cells = 0;
		IVec dirty_min{16, 16, 16};
		IVec dirty_max{-1, -1, -1};
		double last_update = 0.0;
		double last_injected = -1e18;
		explicit Chunk(const IVec &p_coord) : coord(p_coord) {
			heat.assign(4096, 0.0f);
			vel_x.assign(4096, 0.0f);
			vel_y.assign(4096, 0.0f);
			vel_z.assign(4096, 0.0f);
			solid.assign(4096, 0);
			fuel.assign(4096, 0.0f);
			burn.assign(4096, 0.0f);
			fuel_next.assign(4096, 0.0f);
			burn_next.assign(4096, 0.0f);
		}
		void expand_dirty(const IVec &l) {
			dirty_min.x = std::min(dirty_min.x, l.x);
			dirty_min.y = std::min(dirty_min.y, l.y);
			dirty_min.z = std::min(dirty_min.z, l.z);
			dirty_max.x = std::max(dirty_max.x, l.x);
			dirty_max.y = std::max(dirty_max.y, l.y);
			dirty_max.z = std::max(dirty_max.z, l.z);
		}
	};

	static constexpr double CELL_SIZE = 0.25;
	static constexpr double CHUNK_SIZE = 4.0;
	static constexpr int CHUNK_CELLS = 16;
	static constexpr int DOMAIN_DX = 16;
	static constexpr int DOMAIN_DY = 9;
	static constexpr int DOMAIN_DZ = 13;
	static constexpr int DOMAIN_MIN_X = -6;
	static constexpr int DOMAIN_MIN_Y = -1;
	static constexpr int DOMAIN_MIN_Z = -6;
	static constexpr double HEAT_BUOYANCY = 1.2;
	static constexpr double CEIL_JET = 20.0;
	static constexpr int64_t PARTICLE_MAX = 8192;
	static constexpr double PARTICLE_SPAWN_SCALE = 8.0;
	static constexpr double PARTICLE_DEPOSIT = 0.75;
	static constexpr double PARTICLE_DECAY = 0.4;
	static constexpr double PARTICLE_LIFETIME = 14.0;
	static constexpr double PARTICLE_TURB = 1.2;
	static constexpr double HEAT_DIFFUSION = 0.08;
	static constexpr double HEAT_DECAY = 0.8;
	static constexpr double BASE_DIFFUSION = 0.06;
	static constexpr double VELOCITY_DRAG = 0.25;
	static constexpr double MAX_SPEED = 8.0;
	// Fire field tuning (fuel/burn per cell).
	static constexpr double FIRE_GROWTH = 2.5;
	static constexpr double FIRE_CONSUME = 0.5;
	static constexpr double FIRE_HEAT_RATE = 6.0;
	static constexpr double FIRE_SMOKE_RATE = 2.0;
	static constexpr double FIRE_IGNITE_FUEL = 0.15;
	static constexpr double FIRE_IGNITE_HEAT = 1.9;

	std::unordered_map<std::string, MaterialParams> _materials;
	std::vector<Particle> _particles;
	uint32_t _rng_state = 2463534242u;
	std::vector<Chunk *> _grid;
	std::vector<Chunk *> _active;
	std::vector<AABB> _blockers;
	std::vector<AABB> _waters;
	std::vector<AABB> _door_blockers;
	Vector3 _sun_dir = Vector3(0.0, 1.0, 0.0);
	std::vector<Vector3> _omni_pos;
	std::vector<Vector3> _omni_color;
	std::vector<double> _omni_range;
	std::vector<WindZone> _wind_zones;
	Vector3 _wind;
	double _time = 0.0;
	int64_t _cursor = 0;
	int64_t _priority_cursor = 0;
	double _tick_last_ms = 0.0;
	double _tick_avg_ms = 0.0;
	double _tick_max_ms = 0.0;
	int64_t _chunks_updated_last = 0;
	int64_t _rasterize_calls = 0;
	double _rasterize_ms_total = 0.0;

	bool _in_domain(const IVec &c) const;
	int _grid_index(const IVec &c) const;
	Chunk *_get_chunk(const IVec &coord, bool create);
	void _erase_chunk(Chunk *chunk);
	void _rasterize_solids(Chunk *chunk);
	MaterialParams _ensure_material(const std::string &id);
	Vector3 _local_wind(const Vector3 &pos, const Vector3 &global_wind) const;
	MaterialParams _default_params(const std::string &id) const;
	void _inject(const Vector3 &pos, const std::string &mat, double amount, double radius, const Vector3 &velocity, double heat_amount);
	void _spawn_particles(const Vector3 &pos, const std::string &mat, double amount, double radius, const Vector3 &velocity);
	void _update_particles(double dt, const Vector3 &wind);
	double _rand01();
	bool _cell_is_solid(const IVec &cell);
	bool _update_chunk(Chunk *chunk, double dt, const Vector3 &wind);
	void _update_velocity(Chunk *chunk, const IVec &min_c, const IVec &max_c, double dt, const Vector3 &wind);
	void _update_channel(Chunk *chunk, const std::string &mat_id, bool is_heat, const IVec &min_c, const IVec &max_c, double dt);
	void _update_fire(Chunk *chunk, double dt);
	void _activate_border_neighbors(Chunk *chunk, const IVec &scalar_min, const IVec &scalar_max);
	double _cell_value(const std::string &mat_id, const IVec &cell) const;
	bool _is_solid_cell(const IVec &cell) const;
	Vector3 _velocity_at_cell(const IVec &cell) const;
	double _trilinear(const std::string &mat_id, const Vector3 &pos) const;
	static int _idx(const IVec &l) { return l.x + 16 * (l.y + 16 * l.z); }
	static IVec _cell_coord(const Vector3 &pos);
	static Vector3 _cell_center(const IVec &cell);
	static IVec _chunk_of_cell(const IVec &cell);
	static bool _point_in_aabb(const AABB &aabb, const Vector3 &p);
};

} // namespace godot
