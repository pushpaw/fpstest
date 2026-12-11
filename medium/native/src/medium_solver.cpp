#include "medium_solver.hpp"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>

#include <algorithm>
#include <chrono>
#include <cmath>

namespace godot {

static const IVec DIRS6[6] = {IVec{1, 0, 0}, IVec{-1, 0, 0}, IVec{0, 1, 0}, IVec{0, -1, 0}, IVec{0, 0, 1}, IVec{0, 0, -1}};

static double smoothstep(double from, double to, double x);

static std::string to_std(const String &s) {
	return std::string(s.utf8().get_data());
}

static double clampd(double v, double lo, double hi) {
	return std::max(lo, std::min(hi, v));
}

static double lerp_d(double a, double b, double t) {
	return a + (b - a) * t;
}

MediumSolver::MediumSolver() {
	_grid.assign((size_t)(DOMAIN_DX * DOMAIN_DY * DOMAIN_DZ), nullptr);
}

MediumSolver::~MediumSolver() {
	for (Chunk *c : _grid) {
		delete c;
	}
}

void MediumSolver::_bind_methods() {
	ClassDB::bind_method(D_METHOD("register_material", "id", "extinction", "buoyancy", "decay", "diffusion", "particle_transport"), &MediumSolver::register_material);
	ClassDB::bind_method(D_METHOD("set_blockers", "blockers", "waters", "doors"), &MediumSolver::set_blockers);
	ClassDB::bind_method(D_METHOD("set_wind_zones", "zones"), &MediumSolver::set_wind_zones);
	ClassDB::bind_method(D_METHOD("clear_chunks"), &MediumSolver::clear_chunks);
	ClassDB::bind_method(D_METHOD("tick", "dt", "injections", "wind", "chunks_per_tick"), &MediumSolver::tick);
	ClassDB::bind_method(D_METHOD("sample_gas", "pos", "material"), &MediumSolver::sample_gas);
	ClassDB::bind_method(D_METHOD("sample_heat", "pos"), &MediumSolver::sample_heat);
	ClassDB::bind_method(D_METHOD("sample_velocity", "pos"), &MediumSolver::sample_velocity);
	ClassDB::bind_method(D_METHOD("is_solid_at", "pos"), &MediumSolver::is_solid_at);
	ClassDB::bind_method(D_METHOD("sample_visible_density", "pos"), &MediumSolver::sample_visible_density);
	ClassDB::bind_method(D_METHOD("integrate_optical_depth", "from", "to"), &MediumSolver::integrate_optical_depth);
	ClassDB::bind_method(D_METHOD("get_debug_stats"), &MediumSolver::get_debug_stats);
	ClassDB::bind_method(D_METHOD("serialize_chunks"), &MediumSolver::serialize_chunks);
	ClassDB::bind_method(D_METHOD("apply_chunks", "chunks"), &MediumSolver::apply_chunks);
	ClassDB::bind_method(D_METHOD("get_volume_texture_data", "box_min", "box_size", "resolution"), &MediumSolver::get_volume_texture_data);
	ClassDB::bind_method(D_METHOD("set_sun_direction", "dir"), &MediumSolver::set_sun_direction);
	ClassDB::bind_method(D_METHOD("set_volume_omnis", "pos", "color", "range"), &MediumSolver::set_volume_omnis);
	ClassDB::bind_method(D_METHOD("add_fuel", "pos", "amount", "radius"), &MediumSolver::add_fuel);
	ClassDB::bind_method(D_METHOD("ignite_at", "pos", "radius", "strength"), &MediumSolver::ignite_at);
	ClassDB::bind_method(D_METHOD("get_active_fires"), &MediumSolver::get_active_fires);
}

bool MediumSolver::_in_domain(const IVec &c) const {
	int lx = c.x - DOMAIN_MIN_X;
	int ly = c.y - DOMAIN_MIN_Y;
	int lz = c.z - DOMAIN_MIN_Z;
	return lx >= 0 && ly >= 0 && lz >= 0 && lx < DOMAIN_DX && ly < DOMAIN_DY && lz < DOMAIN_DZ;
}

int MediumSolver::_grid_index(const IVec &c) const {
	int lx = c.x - DOMAIN_MIN_X;
	int ly = c.y - DOMAIN_MIN_Y;
	int lz = c.z - DOMAIN_MIN_Z;
	return lx + DOMAIN_DX * (ly + DOMAIN_DY * lz);
}

MediumSolver::Chunk *MediumSolver::_get_chunk(const IVec &coord, bool create) {
	if (!_in_domain(coord)) {
		return nullptr;
	}
	int idx = _grid_index(coord);
	Chunk *chunk = _grid[(size_t)idx];
	if (chunk == nullptr && create) {
		chunk = new Chunk(coord);
		chunk->last_update = _time;
		_rasterize_solids(chunk);
		_grid[(size_t)idx] = chunk;
		_active.push_back(chunk);
	}
	return chunk;
}

void MediumSolver::_erase_chunk(Chunk *chunk) {
	if (chunk == nullptr) {
		return;
	}
	if (_in_domain(chunk->coord)) {
		_grid[(size_t)_grid_index(chunk->coord)] = nullptr;
	}
	for (size_t i = 0; i < _active.size(); i++) {
		if (_active[i] == chunk) {
			_active[i] = _active.back();
			_active.pop_back();
			break;
		}
	}
	delete chunk;
}

void MediumSolver::clear_chunks() {
	for (Chunk *c : _grid) {
		delete c;
	}
	std::fill(_grid.begin(), _grid.end(), nullptr);
	_active.clear();
	_cursor = 0;
}

bool MediumSolver::_point_in_aabb(const AABB &aabb, const Vector3 &p) {
	return p.x >= aabb.position.x && p.x <= aabb.position.x + aabb.size.x &&
			p.y >= aabb.position.y && p.y <= aabb.position.y + aabb.size.y &&
			p.z >= aabb.position.z && p.z <= aabb.position.z + aabb.size.z;
}

static bool aabb_intersects_box(const AABB &a, const Vector3 &minv, const Vector3 &maxv) {
	return a.position.x < maxv.x && a.position.x + a.size.x > minv.x &&
			a.position.y < maxv.y && a.position.y + a.size.y > minv.y &&
			a.position.z < maxv.z && a.position.z + a.size.z > minv.z;
}

void MediumSolver::_rasterize_solids(Chunk *chunk) {
	Vector3 origin((double)chunk->coord.x * CHUNK_SIZE, (double)chunk->coord.y * CHUNK_SIZE, (double)chunk->coord.z * CHUNK_SIZE);
	Vector3 chunk_max = origin + Vector3(CHUNK_SIZE, CHUNK_SIZE, CHUNK_SIZE);
	std::vector<const AABB *> local;
	std::vector<const AABB *> local_doors;
	for (const AABB &b : _blockers) {
		if (aabb_intersects_box(b, origin, chunk_max)) {
			local.push_back(&b);
		}
	}
	for (const AABB &w : _waters) {
		if (aabb_intersects_box(w, origin, chunk_max)) {
			local.push_back(&w);
		}
	}
	for (const AABB &d : _door_blockers) {
		if (aabb_intersects_box(d, origin, chunk_max)) {
			local_doors.push_back(&d);
		}
	}
	if (local.empty() && local_doors.empty()) {
		return;
	}
	_rasterize_calls++;
	auto rast_start = std::chrono::steady_clock::now();
	for (const AABB *b : local) {
		int x0 = std::max(0, (int)std::floor((b->position.x - origin.x) / CELL_SIZE));
		int y0 = std::max(0, (int)std::floor((b->position.y - origin.y) / CELL_SIZE));
		int z0 = std::max(0, (int)std::floor((b->position.z - origin.z) / CELL_SIZE));
		int x1 = std::min(CHUNK_CELLS - 1, (int)std::floor((b->position.x + b->size.x - origin.x) / CELL_SIZE));
		int y1 = std::min(CHUNK_CELLS - 1, (int)std::floor((b->position.y + b->size.y - origin.y) / CELL_SIZE));
		int z1 = std::min(CHUNK_CELLS - 1, (int)std::floor((b->position.z + b->size.z - origin.z) / CELL_SIZE));
		for (int cz = z0; cz <= z1; cz++) {
			for (int cy = y0; cy <= y1; cy++) {
				for (int cx = x0; cx <= x1; cx++) {
					Vector3 center = origin + Vector3((cx + 0.5) * CELL_SIZE, (cy + 0.5) * CELL_SIZE, (cz + 0.5) * CELL_SIZE);
					for (const AABB *b : local) {
						if (_point_in_aabb(*b, center)) {
							chunk->solid[(size_t)_idx(IVec{cx, cy, cz})] = 1;
							break;
						}
					}
				}
			}
		}
		// Door blockers (panels/frames) are thinner than a cell, so they use
		// volume-overlap instead of the center test above.
		Vector3 dmin = origin;
		for (const AABB *b : local_doors) {
			int dx0 = std::max(0, (int)std::floor((b->position.x - origin.x) / CELL_SIZE));
			int dy0 = std::max(0, (int)std::floor((b->position.y - origin.y) / CELL_SIZE));
			int dz0 = std::max(0, (int)std::floor((b->position.z - origin.z) / CELL_SIZE));
			int dx1 = std::min(CHUNK_CELLS - 1, (int)std::floor((b->position.x + b->size.x - origin.x) / CELL_SIZE));
			int dy1 = std::min(CHUNK_CELLS - 1, (int)std::floor((b->position.y + b->size.y - origin.y) / CELL_SIZE));
			int dz1 = std::min(CHUNK_CELLS - 1, (int)std::floor((b->position.z + b->size.z - origin.z) / CELL_SIZE));
			for (int cz = dz0; cz <= dz1; cz++) {
				for (int cy = dy0; cy <= dy1; cy++) {
					for (int cx = dx0; cx <= dx1; cx++) {
						Vector3 cell_min = dmin + Vector3(cx * CELL_SIZE, cy * CELL_SIZE, cz * CELL_SIZE);
						Vector3 cell_max = cell_min + Vector3(CELL_SIZE, CELL_SIZE, CELL_SIZE);
						if (aabb_intersects_box(*b, cell_min, cell_max)) {
							chunk->solid[(size_t)_idx(IVec{cx, cy, cz})] = 1;
						}
					}
				}
			}
		}
	}
	_rasterize_ms_total += std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - rast_start).count();
}

MediumSolver::MaterialParams MediumSolver::_default_params(const std::string &id) const {
	MaterialParams p;
	if (id == "smoke") {
		p.extinction = 1.2;
		p.buoyancy = 0.5;
		p.decay = 0.08;
		p.diffusion = 1.0;
	} else if (id == "fog") {
		p.extinction = 2.5;
		p.buoyancy = 0.0;
		p.decay = 0.02;
		p.diffusion = 0.6;
	} else if (id == "dense_gas") {
		p.extinction = 0.8;
		p.buoyancy = -1.5;
		p.decay = 0.05;
		p.diffusion = 0.8;
	} else if (id.rfind("scent_", 0) == 0) {
		p.extinction = 0.0;
		p.buoyancy = 0.05;
		p.decay = 0.03;
		p.diffusion = 0.7;
	}
	return p;
}

MediumSolver::MaterialParams MediumSolver::_ensure_material(const std::string &id) {
	auto it = _materials.find(id);
	if (it != _materials.end()) {
		return it->second;
	}
	MaterialParams p = _default_params(id);
	_materials[id] = p;
	return p;
}

void MediumSolver::register_material(const String &p_id, double p_extinction, double p_buoyancy, double p_decay, double p_diffusion, bool p_particle_transport) {
	std::string id = to_std(p_id);
	if (id.empty()) {
		return;
	}
	MaterialParams p;
	p.extinction = p_extinction;
	p.buoyancy = p_buoyancy;
	p.decay = p_decay;
	p.diffusion = p_diffusion;
	p.particle_transport = p_particle_transport;
	_materials[id] = p;
}

void MediumSolver::set_blockers(const Array &p_blockers, const Array &p_waters, const Array &p_doors) {
	std::vector<AABB> old_doors = _door_blockers;
	_blockers.clear();
	_waters.clear();
	_door_blockers.clear();
	for (int64_t i = 0; i < p_blockers.size(); i++) {
		_blockers.push_back(static_cast<AABB>(p_blockers[i]));
	}
	for (int64_t i = 0; i < p_waters.size(); i++) {
		_waters.push_back(static_cast<AABB>(p_waters[i]));
	}
	for (int64_t i = 0; i < p_doors.size(); i++) {
		_door_blockers.push_back(static_cast<AABB>(p_doors[i]));
	}
	for (Chunk *chunk : _active) {
		Vector3 origin((double)chunk->coord.x * CHUNK_SIZE, (double)chunk->coord.y * CHUNK_SIZE, (double)chunk->coord.z * CHUNK_SIZE);
		Vector3 chunk_max = origin + Vector3(CHUNK_SIZE, CHUNK_SIZE, CHUNK_SIZE);
		bool affected = false;
		for (const AABB &b : old_doors) {
			if (aabb_intersects_box(b, origin, chunk_max)) {
				affected = true;
				break;
			}
		}
		if (!affected) {
			for (const AABB &b : _door_blockers) {
				if (aabb_intersects_box(b, origin, chunk_max)) {
					affected = true;
					break;
				}
			}
		}
		if (affected) {
			chunk->solid.assign(4096, 0);
			_rasterize_solids(chunk);
		}
	}
}

void MediumSolver::set_wind_zones(const Array &p_zones) {
	_wind_zones.clear();
	for (int64_t i = 0; i < p_zones.size(); i++) {
		Dictionary d = static_cast<Dictionary>(p_zones[i]);
		Vector3 mn = static_cast<Vector3>(d["min"]);
		Vector3 mx = static_cast<Vector3>(d["max"]);
		WindZone z;
		z.bounds = AABB(mn, mx - mn);
		z.mult = (float)static_cast<double>(d["mult"]);
		z.angle = static_cast<double>(d["offset"]);
		z.priority = static_cast<int64_t>(d["priority"]);
		_wind_zones.push_back(z);
	}
}

Vector3 MediumSolver::_local_wind(const Vector3 &pos, const Vector3 &global_wind) const {
	const WindZone *best = nullptr;
	for (const WindZone &z : _wind_zones) {
		if (!_point_in_aabb(z.bounds, pos)) {
			continue;
		}
		if (best == nullptr || z.priority > best->priority || (z.priority == best->priority && z.mult > best->mult)) {
			best = &z;
		}
	}
	if (best == nullptr) {
		return global_wind;
	}
	double ca = std::cos(best->angle);
	double sa = std::sin(best->angle);
	Vector3 rotated(global_wind.x * ca + global_wind.z * sa, 0.0, -global_wind.x * sa + global_wind.z * ca);
	return rotated * (double)best->mult;
}

void MediumSolver::tick(double p_dt, const Array &p_injections, const Vector3 &p_wind, int64_t p_chunks_per_tick) {
	auto tick_start = std::chrono::steady_clock::now();
	_wind = p_wind;
	_time += p_dt;
	for (int64_t i = 0; i < p_injections.size(); i++) {
		Dictionary d = static_cast<Dictionary>(p_injections[i]);
		Vector3 pos = static_cast<Vector3>(d["pos"]);
		std::string mat = to_std(static_cast<String>(d["material"]));
		double amount = static_cast<double>(d["amount"]);
		double radius = static_cast<double>(d["radius"]);
		Vector3 vel = static_cast<Vector3>(d["velocity"]);
		double heat = static_cast<double>(d["heat"]);
		_inject(pos, mat, amount, radius, vel, heat);
	}
	_update_particles(p_dt, p_wind);
	if (_active.empty()) {
		double empty_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - tick_start).count();
		_tick_last_ms = empty_ms;
		_tick_avg_ms = _tick_avg_ms * 0.9 + empty_ms * 0.1;
		_tick_max_ms = std::max(_tick_max_ms, empty_ms);
		_chunks_updated_last = 0;
		return;
	}
	std::vector<Chunk *> snapshot = _active;
	std::vector<Chunk *> priority;
	for (Chunk *c : snapshot) {
		if (c->last_injected >= _time - 0.001) {
			priority.push_back(c);
		}
	}
	std::vector<Chunk *> to_erase;
	int64_t updated = 0;
	auto run_one = [&](Chunk *chunk) {
		if (chunk == nullptr || !_in_domain(chunk->coord) || _grid[(size_t)_grid_index(chunk->coord)] != chunk) {
			return;
		}
		double cdt = clampd(_time - chunk->last_update, p_dt, 2.0);
		if (!_update_chunk(chunk, cdt, p_wind)) {
			to_erase.push_back(chunk);
		}
		chunk->last_update = _time;
		updated++;
	};
	if (!priority.empty()) {
		int64_t pstart = _priority_cursor % (int64_t)priority.size();
		int64_t priority_cap = std::max<int64_t>(p_chunks_per_tick / 2, 1);
		int64_t pcount = std::min<int64_t>(priority_cap, (int64_t)priority.size());
		for (int64_t n = 0; n < pcount; n++) {
			run_one(priority[(size_t)((pstart + n) % (int64_t)priority.size())]);
		}
		_priority_cursor = pstart + pcount;
	}
	int64_t remaining = p_chunks_per_tick - updated;
	if (remaining > 0 && !snapshot.empty()) {
		int64_t start = _cursor % (int64_t)snapshot.size();
		int64_t scanned = 0;
		int64_t done = 0;
		while (done < remaining && scanned < (int64_t)snapshot.size()) {
			Chunk *chunk = snapshot[(size_t)((start + scanned) % (int64_t)snapshot.size())];
			scanned++;
			if (chunk != nullptr && chunk->last_update >= _time - 0.001) {
				continue;
			}
			run_one(chunk);
			done++;
		}
		_cursor = start + scanned;
	}
	for (Chunk *c : to_erase) {
		_erase_chunk(c);
	}
	// Fire field ticks every physics tick for every fire chunk,
	// decoupled from the gas chunk scheduler budget: front spread
	// stays smooth and fast even when gas updates round-robin.
	for (Chunk *c : _active) {
		if (c->has_fire) {
			_update_fire(c, p_dt);
		}
	}
	double tick_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - tick_start).count();
	_tick_last_ms = tick_ms;
	_tick_avg_ms = _tick_avg_ms * 0.9 + tick_ms * 0.1;
	_tick_max_ms = std::max(_tick_max_ms, tick_ms);
	_chunks_updated_last = updated;
}

void MediumSolver::_inject(const Vector3 &pos, const std::string &mat, double amount, double radius, const Vector3 &velocity, double heat_amount) {
	if (amount <= 0.0 && heat_amount <= 0.0) {
		return;
	}
	MaterialParams params = _ensure_material(mat);
	if (amount > 0.0 && params.particle_transport) {
		_spawn_particles(pos, mat, amount, radius, velocity);
	}
	IVec center = _cell_coord(pos);
	int rad = (int)std::ceil(std::max(radius, CELL_SIZE) / CELL_SIZE);
	for (int cz = center.z - rad; cz <= center.z + rad; cz++) {
		for (int cy = center.y - rad; cy <= center.y + rad; cy++) {
			for (int cx = center.x - rad; cx <= center.x + rad; cx++) {
				IVec cell{cx, cy, cz};
				Vector3 c = _cell_center(cell);
				double dist = c.distance_to(pos);
				if (dist >= radius) {
					continue;
				}
				double t = dist / std::max(radius, 0.001);
				double falloff = 1.0 - smoothstep(0.55, 1.0, t);
				if (falloff <= 0.0) {
					continue;
				}
				Chunk *chunk = _get_chunk(_chunk_of_cell(cell), true);
				if (chunk == nullptr) {
					continue;
				}
				IVec local = cell - chunk->coord * CHUNK_CELLS;
				int idx = _idx(local);
				if (chunk->solid[(size_t)idx] != 0) {
					continue;
				}
				if (amount > 0.0 && !params.particle_transport) {
					std::vector<float> &arr = chunk->cells[mat];
					if (arr.empty()) {
						arr.assign(4096, 0.0f);
					}
					arr[(size_t)idx] += (float)(amount * falloff);
				}
				if (heat_amount > 0.0) {
					chunk->heat[(size_t)idx] += (float)(heat_amount * falloff);
				}
				if (velocity != Vector3()) {
					double blend = clampd(falloff * 0.6, 0.0, 1.0);
					chunk->vel_x[(size_t)idx] = (float)lerp_d((double)chunk->vel_x[(size_t)idx], velocity.x, blend);
					chunk->vel_y[(size_t)idx] = (float)lerp_d((double)chunk->vel_y[(size_t)idx], velocity.y, blend);
					chunk->vel_z[(size_t)idx] = (float)lerp_d((double)chunk->vel_z[(size_t)idx], velocity.z, blend);
				}
				chunk->expand_dirty(local);
				chunk->last_injected = _time;
			}
		}
	}
}

double MediumSolver::_rand01() {
	_rng_state ^= _rng_state << 13;
	_rng_state ^= _rng_state >> 17;
	_rng_state ^= _rng_state << 5;
	return (double)(_rng_state >> 8) / 16777216.0;
}

bool MediumSolver::_cell_is_solid(const IVec &cell) {
	Chunk *chunk = _get_chunk(_chunk_of_cell(cell), false);
	if (chunk == nullptr) {
		return false;
	}
	IVec local = cell - chunk->coord * CHUNK_CELLS;
	return chunk->solid[(size_t)_idx(local)] != 0;
}

void MediumSolver::_spawn_particles(const Vector3 &pos, const std::string &mat, double amount, double radius, const Vector3 &velocity) {
	double expected = amount * PARTICLE_SPAWN_SCALE;
	int count = (int)std::floor(expected);
	if (_rand01() < expected - (double)count) {
		count++;
	}
	if (count <= 0) {
		return;
	}
	float w = (float)(amount / (double)count);
	for (int i = 0; i < count && (int64_t)_particles.size() < PARTICLE_MAX; i++) {
		Vector3 off;
		for (int tries = 0; tries < 8; tries++) {
			off = Vector3(_rand01() * 2.0 - 1.0, _rand01() * 2.0 - 1.0, _rand01() * 2.0 - 1.0);
			double l2 = off.length_squared();
			if (l2 <= 1.0 && l2 > 0.0001) {
				off = off * (radius * std::cbrt(_rand01()) / std::sqrt(l2));
				break;
			}
			off = Vector3();
		}
		Particle p;
		p.pos = pos + off;
		if (_cell_is_solid(_cell_coord(p.pos))) {
			continue;
		}
		p.vel = velocity + Vector3(_rand01() - 0.5, _rand01() - 0.5, _rand01() - 0.5) * 0.2;
		p.material = mat;
		p.weight = w;
		p.age = 0.0f;
		_particles.push_back(p);
	}
}

void MediumSolver::_update_particles(double dt, const Vector3 &wind) {
	(void)wind;
	if (_particles.empty()) {
		return;
	}
	double sub_dt = dt * 0.5;
	int substeps = dt > 0.03 ? 2 : 1;
	if (substeps == 1) {
		sub_dt = dt;
	}
	for (int s = 0; s < substeps; s++) {
		for (int64_t i = (int64_t)_particles.size() - 1; i >= 0; i--) {
			Particle &p = _particles[(size_t)i];
			MaterialParams params = _ensure_material(p.material);
			IVec pcell = _cell_coord(p.pos);
			Chunk *pchunk = _get_chunk(_chunk_of_cell(pcell), false);
			Vector3 gv = pchunk != nullptr ? _velocity_at_cell(pcell) : Vector3();
			double heat = 0.0;
			bool cur_solid = false;
			if (pchunk != nullptr) {
				IVec plocal = pcell - pchunk->coord * CHUNK_CELLS;
				int pidx = _idx(plocal);
				heat = (double)pchunk->heat[(size_t)pidx];
				cur_solid = pchunk->solid[(size_t)pidx] != 0;
			}
			Vector3 target = gv;
			target.y += std::tanh(params.buoyancy) * 1.0 + std::min(heat, 2.0) * 0.35;
			double blend = 1.0 - std::exp(-3.0 * sub_dt);
			p.vel = p.vel.lerp(target, blend);
			p.vel.x += (float)((_rand01() - 0.5) * 2.0 * PARTICLE_TURB * sub_dt);
			p.vel.y += (float)((_rand01() - 0.5) * 0.8 * PARTICLE_TURB * sub_dt);
			p.vel.z += (float)((_rand01() - 0.5) * 2.0 * PARTICLE_TURB * sub_dt);
			Vector3 trial = p.pos;
			trial.x += p.vel.x * (float)sub_dt;
			if (!_cell_is_solid(_cell_coord(trial))) {
				p.pos.x = trial.x;
			} else {
				p.vel.x = 0.0f;
			}
			trial = p.pos;
			trial.z += p.vel.z * (float)sub_dt;
			if (!_cell_is_solid(_cell_coord(trial))) {
				p.pos.z = trial.z;
			} else {
				p.vel.z = 0.0f;
			}
			trial = p.pos;
			trial.y += p.vel.y * (float)sub_dt;
			if (!_cell_is_solid(_cell_coord(trial))) {
				p.pos.y = trial.y;
			} else {
				p.vel.y = 0.0f;
			}
			p.age += (float)sub_dt;
			p.weight *= (float)std::exp(-std::max(params.decay, PARTICLE_DECAY) * sub_dt);
			bool dead = p.age > PARTICLE_LIFETIME || p.weight < 0.0005f;
			IVec cell = _cell_coord(p.pos);
			IVec cc = _chunk_of_cell(cell);
			if (!_in_domain(cc)) {
				dead = true;
			}
			if (!dead && p.weight > 0.0f) {
				float total_deposit = p.weight * (float)PARTICLE_DEPOSIT * (float)sub_dt;
				float center_share = 1.0f / (1.0f + p.age * 0.55f);
				float side_share = (1.0f - center_share) / 6.0f;
				auto deposit_at = [&](const IVec &target_cell, float amount) {
					IVec tcc = _chunk_of_cell(target_cell);
					if (!_in_domain(tcc)) {
						return;
					}
					Chunk *chunk = _get_chunk(tcc, true);
					if (chunk == nullptr) {
						return;
					}
					IVec tlocal = target_cell - chunk->coord * CHUNK_CELLS;
					int tidx = _idx(tlocal);
					if (chunk->solid[(size_t)tidx] != 0) {
						return;
					}
					std::vector<float> &arr = chunk->cells[p.material];
					if (arr.empty()) {
						arr.assign(4096, 0.0f);
					}
					arr[(size_t)tidx] += amount;
					chunk->expand_dirty(tlocal);
				};
				static const IVec OFFS[6] = {{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}};
				for (int o = 0; o < 6; o++) {
					deposit_at(cell + OFFS[o], total_deposit * side_share);
				}
				deposit_at(cell, total_deposit * center_share);
			}
			if (dead) {
				_particles[(size_t)i] = _particles.back();
				_particles.pop_back();
			}
		}
	}
}

static double smoothstep(double from, double to, double x) {
	double t = clampd((x - from) / (to - from), 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}

bool MediumSolver::_update_chunk(Chunk *chunk, double dt, const Vector3 &wind) {
	IVec min_c{std::max(chunk->dirty_min.x - 1, 0), std::max(chunk->dirty_min.y - 1, 0), std::max(chunk->dirty_min.z - 1, 0)};
	IVec max_c{std::min(chunk->dirty_max.x + 1, 15), std::min(chunk->dirty_max.y + 1, 15), std::min(chunk->dirty_max.z + 1, 15)};
	if (max_c.x < min_c.x || max_c.y < min_c.y || max_c.z < min_c.z) {
		return false;
	}
	int substeps = dt > 0.25 ? 2 : 1;
	double sub_dt = dt / (double)substeps;
	std::vector<std::string> ids;
	ids.reserve(chunk->cells.size() + 1);
	for (auto &kv : chunk->cells) {
		ids.push_back(kv.first);
	}
	ids.push_back("__heat");
	for (int s = 0; s < substeps; s++) {
		_update_velocity(chunk, min_c, max_c, sub_dt, wind);
		for (const std::string &id : ids) {
			_update_channel(chunk, id, id == "__heat", min_c, max_c, sub_dt);
		}
	}
	IVec new_min{16, 16, 16};
	IVec new_max{-1, -1, -1};
	bool alive = false;
	for (int cz = min_c.z; cz <= max_c.z; cz++) {
		for (int cy = min_c.y; cy <= max_c.y; cy++) {
			for (int cx = min_c.x; cx <= max_c.x; cx++) {
				int idx = _idx(IVec{cx, cy, cz});
				if (chunk->solid[(size_t)idx] != 0) {
					continue;
				}
				bool any = chunk->heat[(size_t)idx] > 0.05f;
				if (!any) {
					for (auto &kv : chunk->cells) {
						if (kv.second[(size_t)idx] > (kv.first.rfind("scent_", 0) == 0 ? 0.15f : 0.004f)) {
							any = true;
							break;
						}
					}
				}
				if (any) {
					alive = true;
					new_min = IVec{std::min(new_min.x, cx), std::min(new_min.y, cy), std::min(new_min.z, cz)};
					new_max = IVec{std::max(new_max.x, cx), std::max(new_max.y, cy), std::max(new_max.z, cz)};
				}
			}
		}
	}
	if (!alive) {
		chunk->dirty_min = IVec{16, 16, 16};
		chunk->dirty_max = IVec{-1, -1, -1};
		return false;
	}
	chunk->dirty_min = new_min;
	chunk->dirty_max = new_max;
	_activate_border_neighbors(chunk, new_min, new_max);
	return true;
}

struct VelViews {
	const float *comps[7][3] = {};
	const uint8_t *solid[7] = {};
};

static Vector3 fetch_neighbor_vel(const VelViews &v, const IVec &l, int axis, int sgn) {
	IVec nl = l;
	int set = 0;
	if (axis == 0) {
		nl.x += sgn;
		if (nl.x > 15) {
			set = 1;
			nl.x = 0;
		} else if (nl.x < 0) {
			set = 2;
			nl.x = 15;
		}
	} else if (axis == 1) {
		nl.y += sgn;
		if (nl.y > 15) {
			set = 3;
			nl.y = 0;
		} else if (nl.y < 0) {
			set = 4;
			nl.y = 15;
		}
	} else {
		nl.z += sgn;
		if (nl.z > 15) {
			set = 5;
			nl.z = 0;
		} else if (nl.z < 0) {
			set = 6;
			nl.z = 15;
		}
	}
	int idx = nl.x + 16 * (nl.y + 16 * nl.z);
	if (v.comps[set][0] == nullptr || (v.solid[set] != nullptr && v.solid[set][idx] != 0)) {
		return Vector3();
	}
	return Vector3(v.comps[set][0][idx], v.comps[set][1][idx], v.comps[set][2][idx]);
}

void MediumSolver::_update_velocity(Chunk *chunk, const IVec &min_c, const IVec &max_c, double dt, const Vector3 &wind) {
	struct BuoyEntry {
		const float *arr;
		double buoyancy;
	};
	std::vector<BuoyEntry> buoy_entries;
	for (auto &kv : chunk->cells) {
		buoy_entries.push_back(BuoyEntry{kv.second.data(), _ensure_material(kv.first).buoyancy});
	}
	VelViews views;
	views.comps[0][0] = chunk->vel_x.data();
	views.comps[0][1] = chunk->vel_y.data();
	views.comps[0][2] = chunk->vel_z.data();
	views.solid[0] = chunk->solid.data();
	for (int i = 0; i < 6; i++) {
		Chunk *nb = _get_chunk(chunk->coord + DIRS6[i], false);
		int set = i + 1;
		if (nb != nullptr) {
			views.comps[set][0] = nb->vel_x.data();
			views.comps[set][1] = nb->vel_y.data();
			views.comps[set][2] = nb->vel_z.data();
			views.solid[set] = nb->solid.data();
		}
	}
	std::vector<float> next_x = chunk->vel_x;
	std::vector<float> next_y = chunk->vel_y;
	std::vector<float> next_z = chunk->vel_z;
	double drag = std::exp(-VELOCITY_DRAG * dt);
	double avg_mix = clampd(0.35 * dt, 0.0, 0.4);
	double wind_mix = clampd(0.9 * dt, 0.0, 1.0);
	for (int cz = min_c.z; cz <= max_c.z; cz++) {
		for (int cy = min_c.y; cy <= max_c.y; cy++) {
			for (int cx = min_c.x; cx <= max_c.x; cx++) {
				IVec local{cx, cy, cz};
				int idx = _idx(local);
				if (chunk->solid[(size_t)idx] != 0) {
					next_x[(size_t)idx] = 0.0f;
					next_y[(size_t)idx] = 0.0f;
					next_z[(size_t)idx] = 0.0f;
					continue;
				}
				Vector3 v(chunk->vel_x[(size_t)idx], chunk->vel_y[(size_t)idx], chunk->vel_z[(size_t)idx]);
				Vector3 avg;
				int ncount = 0;
				for (int axis = 0; axis < 3; axis++) {
					for (int si = 0; si < 2; si++) {
						int sgn = si == 0 ? 1 : -1;
						IVec nl = local;
						if (axis == 0) nl.x += sgn;
						else if (axis == 1) nl.y += sgn;
						else nl.z += sgn;
						bool border = nl.x < 0 || nl.x > 15 || nl.y < 0 || nl.y > 15 || nl.z < 0 || nl.z > 15;
						Vector3 nv;
						if (!border) {
							int nidx = _idx(nl);
							if (chunk->solid[(size_t)nidx] != 0) {
								continue;
							}
							nv = Vector3(chunk->vel_x[(size_t)nidx], chunk->vel_y[(size_t)nidx], chunk->vel_z[(size_t)nidx]);
						} else {
							nv = fetch_neighbor_vel(views, local, axis, sgn);
							if (nv == Vector3() && views.comps[axis == 0 ? (sgn > 0 ? 1 : 2) : axis == 1 ? (sgn > 0 ? 3 : 4)
									: (sgn > 0 ? 5 : 6)][0] == nullptr) {
								continue;
							}
						}
						avg += nv;
						ncount += 1;
					}
				}
				if (ncount > 0) {
					v = v.lerp(avg / (double)ncount, avg_mix);
				}
				if (v.length_squared() > 4.0) {
					Vector3 back_pos = _cell_center(chunk->coord * CHUNK_CELLS + local) - v * dt;
					v = sample_velocity(back_pos).lerp(v, 0.25);
				}
				double buoy = (double)chunk->heat[(size_t)idx] * HEAT_BUOYANCY;
				for (const BuoyEntry &e : buoy_entries) {
					buoy += (double)e.arr[idx] * e.buoyancy;
				}
				v.y += std::tanh(buoy) * 2.2 * dt;
				bool solid_above = false;
				if (local.y < 15) {
					solid_above = chunk->solid[(size_t)_idx(IVec{local.x, local.y + 1, local.z})] != 0;
				} else if (views.solid[3] != nullptr) {
					solid_above = views.solid[3][local.x + 256 * local.z] != 0;
				}
				if (solid_above) {
					v.y *= 0.25;
					if (local.x > 0 && local.x < 15 && local.z > 0 && local.z < 15) {
						auto conc_at = [&](const IVec &p) {
							double total = 0.0;
							int pidx = _idx(p);
							for (const BuoyEntry &e : buoy_entries) {
								total += (double)e.arr[(size_t)pidx];
							}
							return total;
						};
						double gx = (conc_at(IVec{local.x + 1, local.y, local.z}) - conc_at(IVec{local.x - 1, local.y, local.z})) * 0.5;
						double gz = (conc_at(IVec{local.x, local.y, local.z + 1}) - conc_at(IVec{local.x, local.y, local.z - 1})) * 0.5;
						v.x += -gx * CEIL_JET * dt;
						v.z += -gz * CEIL_JET * dt;
					}
				}
				Vector3 local_wind = _local_wind(_cell_center(chunk->coord * CHUNK_CELLS + local), wind);
				v = v.lerp(local_wind, wind_mix);
				v *= drag;
				if (v.length() > MAX_SPEED) {
					v = v.normalized() * MAX_SPEED;
				}
				next_x[(size_t)idx] = (float)v.x;
				next_y[(size_t)idx] = (float)v.y;
				next_z[(size_t)idx] = (float)v.z;
			}
		}
	}
	chunk->vel_x = std::move(next_x);
	chunk->vel_y = std::move(next_y);
	chunk->vel_z = std::move(next_z);
}

struct ChanViews {
	const float *arr[7] = {};
	const uint8_t *solid[7] = {};
};

static inline float fetch_neighbor_scalar(const ChanViews &v, const IVec &l, int axis, int sgn, float center) {
	IVec nl = l;
	int set = 0;
	if (axis == 0) {
		nl.x += sgn;
		if (nl.x > 15) {
			set = 1;
			nl.x = 0;
		} else if (nl.x < 0) {
			set = 2;
			nl.x = 15;
		}
	} else if (axis == 1) {
		nl.y += sgn;
		if (nl.y > 15) {
			set = 3;
			nl.y = 0;
		} else if (nl.y < 0) {
			set = 4;
			nl.y = 15;
		}
	} else {
		nl.z += sgn;
		if (nl.z > 15) {
			set = 5;
			nl.z = 0;
		} else if (nl.z < 0) {
			set = 6;
			nl.z = 15;
		}
	}
	int idx = nl.x + 16 * (nl.y + 16 * nl.z);
	if (v.arr[set] == nullptr) {
		return 0.0f;
	}
	if (v.solid[set] != nullptr && v.solid[set][idx] != 0) {
		return center;
	}
	return v.arr[set][idx];
}

void MediumSolver::_update_channel(Chunk *chunk, const std::string &mat_id, bool is_heat, const IVec &min_c, const IVec &max_c, double dt) {
	double diffusion = is_heat ? HEAT_DIFFUSION : BASE_DIFFUSION * _ensure_material(mat_id).diffusion;
	double decay = is_heat ? HEAT_DECAY : _ensure_material(mat_id).decay;
	std::vector<float> *src_ptr = nullptr;
	if (is_heat) {
		src_ptr = &chunk->heat;
	} else {
		auto it = chunk->cells.find(mat_id);
		if (it == chunk->cells.end()) {
			it = chunk->cells.emplace(mat_id, std::vector<float>(4096, 0.0f)).first;
		}
		src_ptr = &it->second;
	}
	const std::vector<float> &src = *src_ptr;
	ChanViews views;
	views.arr[0] = src.data();
	views.solid[0] = chunk->solid.data();
	for (int i = 0; i < 6; i++) {
		int set = i + 1;
		Chunk *nb = _get_chunk(chunk->coord + DIRS6[i], false);
		if (nb == nullptr) {
			continue;
		}
		views.solid[set] = nb->solid.data();
		if (is_heat) {
			views.arr[set] = nb->heat.data();
		} else {
			auto nit = nb->cells.find(mat_id);
			if (nit != nb->cells.end()) {
				views.arr[set] = nit->second.data();
			}
		}
	}
	std::vector<float> next = src;
	double diff_coef = clampd(diffusion * dt / (CELL_SIZE * CELL_SIZE), 0.0, 0.16);
	double decay_factor = std::exp(-decay * dt);
	float max_val = 0.0f;
	const int axis_of_dir[6] = {0, 0, 1, 1, 2, 2};
	const int sign_of_dir[6] = {1, -1, 1, -1, 1, -1};
	for (int cz = min_c.z; cz <= max_c.z; cz++) {
		for (int cy = min_c.y; cy <= max_c.y; cy++) {
			for (int cx = min_c.x; cx <= max_c.x; cx++) {
				IVec local{cx, cy, cz};
				int idx = _idx(local);
				if (chunk->solid[(size_t)idx] != 0) {
					next[(size_t)idx] = 0.0f;
					continue;
				}
				float center = src[(size_t)idx];
				Vector3 vel(chunk->vel_x[(size_t)idx], chunk->vel_y[(size_t)idx], chunk->vel_z[(size_t)idx]);
				float neighbors[6];
				for (int d = 0; d < 6; d++) {
					neighbors[d] = fetch_neighbor_scalar(views, local, axis_of_dir[d], sign_of_dir[d], center);
				}
				double diff_sum = 0.0;
				for (int d = 0; d < 6; d++) {
					diff_sum += (double)neighbors[d] - (double)center;
				}
				double vel_components[3] = {vel.x, vel.y, vel.z};
				double adv_sum = 0.0;
				for (int axis = 0; axis < 3; axis++) {
					double va = vel_components[axis];
					if (std::abs(va) < 1e-9) {
						continue;
					}
					int upwind_idx = axis * 2 + (va > 0.0 ? 1 : 0);
					double grad_term = va > 0.0 ? ((double)neighbors[upwind_idx] - (double)center) : ((double)center - (double)neighbors[upwind_idx]);
					adv_sum += va / CELL_SIZE * grad_term;
				}
				double diff_term = diff_coef * diff_sum;
				double adv_term = adv_sum * dt;
				double total_out = diff_coef * 6.0 + (std::abs(vel.x) + std::abs(vel.y) + std::abs(vel.z)) * dt / CELL_SIZE;
				if (total_out > 0.9) {
					double scale = 0.9 / total_out;
					diff_term *= scale;
					adv_term *= scale;
				}
				float nv = (float)std::max((center + diff_term + adv_term) * decay_factor, 0.0);
				next[(size_t)idx] = nv;
				max_val = std::max(max_val, nv);
			}
		}
	}
	if (is_heat) {
		chunk->heat = std::move(next);
	} else if (max_val <= (mat_id.rfind("scent_", 0) == 0 ? 0.15f : 0.004f)) {
		chunk->cells.erase(mat_id);
	} else {
		chunk->cells[mat_id] = std::move(next);
	}
}

void MediumSolver::_activate_border_neighbors(Chunk *chunk, const IVec &scalar_min, const IVec &scalar_max) {
	for (int i = 0; i < 6; i++) {
		IVec dir = DIRS6[i];
		bool touch = false;
		if (dir.x == 1) touch = scalar_max.x >= 15;
		else if (dir.x == -1) touch = scalar_min.x <= 0;
		else if (dir.y == 1) touch = scalar_max.y >= 15;
		else if (dir.y == -1) touch = scalar_min.y <= 0;
		else if (dir.z == 1) touch = scalar_max.z >= 15;
		else if (dir.z == -1) touch = scalar_min.z <= 0;
		if (!touch) {
			continue;
		}
		Chunk *neighbor = _get_chunk(chunk->coord + dir, true);
		if (neighbor == nullptr) {
			continue;
		}
		for (auto &kv : chunk->cells) {
			if (neighbor->cells.find(kv.first) == neighbor->cells.end()) {
				neighbor->cells[kv.first] = std::vector<float>(4096, 0.0f);
			}
		}
		for (int a = 0; a < CHUNK_CELLS; a++) {
			for (int b = 0; b < CHUNK_CELLS; b++) {
				IVec local{0, 0, 0};
				if (dir.x == 1) local = IVec{0, a, b};
				else if (dir.x == -1) local = IVec{15, a, b};
				else if (dir.y == 1) local = IVec{a, 0, b};
				else if (dir.y == -1) local = IVec{a, 15, b};
				else if (dir.z == 1) local = IVec{a, b, 0};
				else local = IVec{a, b, 15};
				neighbor->expand_dirty(local);
			}
		}
	}
}

double MediumSolver::_cell_value(const std::string &mat_id, const IVec &cell) const {
	Chunk *chunk = const_cast<MediumSolver *>(this)->_get_chunk(_chunk_of_cell(cell), false);
	if (chunk == nullptr) {
		return 0.0;
	}
	IVec local = cell - chunk->coord * CHUNK_CELLS;
	int idx = _idx(local);
	if (chunk->solid[(size_t)idx] != 0) {
		return 0.0;
	}
	if (mat_id == "__heat") {
		return (double)chunk->heat[(size_t)idx];
	}
	auto it = chunk->cells.find(mat_id);
	if (it == chunk->cells.end()) {
		return 0.0;
	}
	return (double)it->second[(size_t)idx];
}

Vector3 MediumSolver::_velocity_at_cell(const IVec &cell) const {
	Chunk *chunk = const_cast<MediumSolver *>(this)->_get_chunk(_chunk_of_cell(cell), false);
	if (chunk == nullptr) {
		return Vector3();
	}
	IVec local = cell - chunk->coord * CHUNK_CELLS;
	int idx = _idx(local);
	if (chunk->solid[(size_t)idx] != 0) {
		return Vector3();
	}
	return Vector3(chunk->vel_x[(size_t)idx], chunk->vel_y[(size_t)idx], chunk->vel_z[(size_t)idx]);
}

bool MediumSolver::_is_solid_cell(const IVec &cell) const {
	Chunk *chunk = const_cast<MediumSolver *>(this)->_get_chunk(_chunk_of_cell(cell), false);
	if (chunk == nullptr) {
		return false;
	}
	IVec local = cell - chunk->coord * CHUNK_CELLS;
	return chunk->solid[(size_t)_idx(local)] != 0;
}

double MediumSolver::_trilinear(const std::string &mat_id, const Vector3 &pos) const {
	Vector3 f = pos / CELL_SIZE - Vector3(0.5, 0.5, 0.5);
	IVec base{(int)std::floor(f.x), (int)std::floor(f.y), (int)std::floor(f.z)};
	Vector3 frac = f - Vector3((double)base.x, (double)base.y, (double)base.z);
	double result = 0.0;
	for (int sx = 0; sx < 2; sx++) {
		for (int sy = 0; sy < 2; sy++) {
			for (int sz = 0; sz < 2; sz++) {
				double w = (sx == 1 ? frac.x : 1.0 - frac.x) * (sy == 1 ? frac.y : 1.0 - frac.y) * (sz == 1 ? frac.z : 1.0 - frac.z);
				result += _cell_value(mat_id, IVec{base.x + sx, base.y + sy, base.z + sz}) * w;
			}
		}
	}
	return result;
}

double MediumSolver::sample_gas(const Vector3 &p_pos, const String &p_material) {
	return _trilinear(to_std(p_material), p_pos);
}

double MediumSolver::sample_heat(const Vector3 &p_pos) {
	return _trilinear("__heat", p_pos);
}

bool MediumSolver::is_solid_at(const Vector3 &p_pos) {
	return _cell_is_solid(_cell_coord(p_pos));
}

Vector3 MediumSolver::sample_velocity(const Vector3 &p_pos) {
	Vector3 f = p_pos / CELL_SIZE - Vector3(0.5, 0.5, 0.5);
	IVec base{(int)std::floor(f.x), (int)std::floor(f.y), (int)std::floor(f.z)};
	Vector3 frac = f - Vector3((double)base.x, (double)base.y, (double)base.z);
	Vector3 result;
	for (int sx = 0; sx < 2; sx++) {
		for (int sy = 0; sy < 2; sy++) {
			for (int sz = 0; sz < 2; sz++) {
				double w = (sx == 1 ? frac.x : 1.0 - frac.x) * (frac.y != 0 || sy == 1 ? (sy == 1 ? frac.y : 1.0 - frac.y) : 1.0) * (sz == 1 ? frac.z : 1.0 - frac.z);
				(void)w;
				double wy = sy == 1 ? frac.y : 1.0 - frac.y;
				double wz = sz == 1 ? frac.z : 1.0 - frac.z;
				double ww = (sx == 1 ? frac.x : 1.0 - frac.x) * wy * wz;
				result += _velocity_at_cell(IVec{base.x + sx, base.y + sy, base.z + sz}) * ww;
			}
		}
	}
	return result;
}

double MediumSolver::sample_visible_density(const Vector3 &p_pos) {
	IVec cell = _cell_coord(p_pos);
	Chunk *chunk = _get_chunk(_chunk_of_cell(cell), false);
	if (chunk == nullptr) {
		return 0.0;
	}
	IVec local = cell - chunk->coord * CHUNK_CELLS;
	int idx = _idx(local);
	if (chunk->solid[(size_t)idx] != 0) {
		return 0.0;
	}
	double total = 0.0;
	for (auto &kv : chunk->cells) {
		total += (double)kv.second[(size_t)idx] * _ensure_material(kv.first).extinction;
	}
	return total;
}

double MediumSolver::integrate_optical_depth(const Vector3 &p_from, const Vector3 &p_to) {
	double length = p_from.distance_to(p_to);
	if (length < 0.001) {
		return 0.0;
	}
	int steps = (int)clampd(std::ceil(length / (CELL_SIZE * 2.0)), 1.0, 220.0);
	double total = 0.0;
	for (int i = 0; i < steps; i++) {
		double t = (i + 0.5) / (double)steps;
		total += sample_visible_density(p_from.lerp(p_to, t)) * (length / (double)steps);
		if (total > 7.0) {
			break;
		}
	}
	return total;
}

Dictionary MediumSolver::get_debug_stats() {
	Dictionary d;
	d["active_chunks"] = (int64_t)_active.size();
	d["particles"] = (int64_t)_particles.size();
	d["materials"] = (int64_t)_materials.size();
	d["time"] = _time;
	d["wind"] = _wind;
	d["tick_ms"] = _tick_last_ms;
	d["tick_avg_ms"] = _tick_avg_ms;
	d["tick_max_ms"] = _tick_max_ms;
	d["chunks_updated"] = _chunks_updated_last;
	d["cells_active"] = (int64_t)_active.size() * 4096;
	d["rasterize_calls"] = _rasterize_calls;
	d["rasterize_avg_ms"] = _rasterize_ms_total / (double)std::max<int64_t>(_rasterize_calls, 1);
	int64_t fire_cells = 0;
	for (Chunk *c : _active) {
		if (c->has_fire) {
			fire_cells += c->fire_cells;
		}
	}
	d["fire_cells"] = fire_cells;
	return d;
}

static PackedByteArray quantize_array(const std::vector<float> &arr, double scale) {
	PackedByteArray bytes;
	bytes.resize(4096);
	uint8_t *p = bytes.ptrw();
	for (int i = 0; i < 4096 && i < (int)arr.size(); i++) {
		double v = clampd((double)arr[(size_t)i] / scale, 0.0, 1.0);
		p[i] = (uint8_t)(v * 255.0);
	}
	return bytes;
}

static PackedByteArray quantize_offset_array(const std::vector<float> &arr, double max_abs) {
	PackedByteArray bytes;
	bytes.resize(4096);
	uint8_t *p = bytes.ptrw();
	for (int i = 0; i < 4096 && i < (int)arr.size(); i++) {
		double v = clampd((double)arr[(size_t)i] / max_abs * 127.0 + 128.0, 0.0, 255.0);
		p[i] = (uint8_t)v;
	}
	return bytes;
}

static std::vector<float> dequantize_array(const PackedByteArray &bytes, double scale) {
	std::vector<float> out(4096, 0.0f);
	const uint8_t *p = bytes.ptr();
	int64_t n = std::min<int64_t>(bytes.size(), 4096);
	for (int64_t i = 0; i < n; i++) {
		out[(size_t)i] = (float)p[i] / 255.0f * (float)scale;
	}
	return out;
}

static std::vector<float> dequantize_offset_array(const PackedByteArray &bytes, double max_abs) {
	std::vector<float> out(4096, 0.0f);
	const uint8_t *p = bytes.ptr();
	int64_t n = std::min<int64_t>(bytes.size(), 4096);
	for (int64_t i = 0; i < n; i++) {
		out[(size_t)i] = (float)(((double)(int)p[i] - 128.0) / 127.0 * max_abs);
	}
	return out;
}

Array MediumSolver::serialize_chunks() {
	Array result;
	for (Chunk *chunk : _active) {
		Dictionary mats;
		for (auto &kv : chunk->cells) {
			mats[String(kv.first.c_str())] = quantize_array(kv.second, 25.0);
		}
		Dictionary rec;
		Array coord;
		coord.append(chunk->coord.x);
		coord.append(chunk->coord.y);
		coord.append(chunk->coord.z);
		rec["coord"] = coord;
		rec["materials"] = mats;
		rec["heat"] = quantize_array(chunk->heat, 20.0);
		rec["vel_x"] = quantize_offset_array(chunk->vel_x, 10.0);
		rec["vel_y"] = quantize_offset_array(chunk->vel_y, 10.0);
		rec["vel_z"] = quantize_offset_array(chunk->vel_z, 10.0);
		if (chunk->has_fire) {
			rec["fuel"] = quantize_array(chunk->fuel, 4.0);
			rec["burn"] = quantize_array(chunk->burn, 3.0);
		}
		result.append(rec);
	}
	return result;
}

void MediumSolver::apply_chunks(const Array &p_chunks) {
	clear_chunks();
	for (int64_t i = 0; i < p_chunks.size(); i++) {
		Dictionary rec = static_cast<Dictionary>(p_chunks[i]);
		Array coord_arr = static_cast<Array>(rec["coord"]);
		if (coord_arr.size() < 3) {
			continue;
		}
		IVec coord{(int)static_cast<int64_t>(coord_arr[0]), (int)static_cast<int64_t>(coord_arr[1]), (int)static_cast<int64_t>(coord_arr[2])};
		Chunk *chunk = _get_chunk(coord, true);
		if (chunk == nullptr) {
			continue;
		}
		chunk->heat = dequantize_array(static_cast<PackedByteArray>(rec["heat"]), 20.0);
		chunk->vel_x = dequantize_offset_array(static_cast<PackedByteArray>(rec["vel_x"]), 10.0);
		chunk->vel_y = dequantize_offset_array(static_cast<PackedByteArray>(rec["vel_y"]), 10.0);
		chunk->vel_z = dequantize_offset_array(static_cast<PackedByteArray>(rec["vel_z"]), 10.0);
		Dictionary mats = static_cast<Dictionary>(rec["materials"]);
		for (int64_t k = 0; k < mats.keys().size(); k++) {
			String key = static_cast<String>(mats.keys()[k]);
			chunk->cells[to_std(key)] = dequantize_array(static_cast<PackedByteArray>(mats[key]), 25.0);
		}
		if (rec.has("fuel")) {
			chunk->fuel = dequantize_array(static_cast<PackedByteArray>(rec["fuel"]), 4.0);
			chunk->has_fire = true;
		}
		if (rec.has("burn")) {
			chunk->burn = dequantize_array(static_cast<PackedByteArray>(rec["burn"]), 3.0);
			chunk->has_fire = true;
		}
		chunk->dirty_min = IVec{16, 16, 16};
		chunk->dirty_max = IVec{-1, -1, -1};
		for (int cz = 0; cz < 16; cz++) {
			for (int cy = 0; cy < 16; cy++) {
				for (int cx = 0; cx < 16; cx++) {
					int idx = _idx(IVec{cx, cy, cz});
					if (chunk->solid[(size_t)idx] != 0) {
						continue;
					}
					bool any = chunk->heat[(size_t)idx] > 0.05f;
					if (!any && chunk->has_fire) {
						any = chunk->burn[(size_t)idx] > 0.02f || chunk->fuel[(size_t)idx] > 0.25f;
					}
				if (!any && chunk->has_fire) {
					any = chunk->burn[(size_t)idx] > 0.02f || chunk->fuel[(size_t)idx] > 0.25f;
				}
					if (!any) {
						for (auto &kv : chunk->cells) {
							if (kv.second[(size_t)idx] > (kv.first.rfind("scent_", 0) == 0 ? 0.15f : 0.004f)) {
								any = true;
								break;
							}
						}
					}
					if (any) {
						chunk->expand_dirty(IVec{cx, cy, cz});
					}
				}
			}
		}
		chunk->last_update = _time;
	}
}

void MediumSolver::add_fuel(const Vector3 &p_pos, double p_amount, double p_radius) {
	if (p_amount == 0.0) {
		return;
	}
	IVec center = _cell_coord(p_pos);
	int rad = (int)std::ceil(std::max(p_radius, CELL_SIZE) / CELL_SIZE);
	for (int cz = center.z - rad; cz <= center.z + rad; cz++) {
		for (int cy = center.y - rad; cy <= center.y + rad; cy++) {
			for (int cx = center.x - rad; cx <= center.x + rad; cx++) {
				IVec cell{cx, cy, cz};
				Vector3 c = _cell_center(cell);
				double dist = c.distance_to(p_pos);
				if (dist >= p_radius) {
					continue;
				}
				double t = dist / std::max(p_radius, 0.001);
				double falloff = 1.0 - smoothstep(0.55, 1.0, t);
				if (falloff <= 0.0) {
					continue;
				}
				Chunk *chunk = _get_chunk(_chunk_of_cell(cell), true);
				if (chunk == nullptr) {
					continue;
				}
				IVec local = cell - chunk->coord * CHUNK_CELLS;
				int idx = _idx(local);
				if (chunk->solid[(size_t)idx] != 0) {
					continue;
				}
				double nv = (double)chunk->fuel[(size_t)idx] + p_amount * falloff;
				chunk->fuel[(size_t)idx] = (float)clampd(nv, 0.0, 4.0);
				if (chunk->fuel[(size_t)idx] > 0.001f) {
					chunk->has_fire = true;
				}
				chunk->expand_dirty(local);
				chunk->last_injected = _time;
			}
		}
	}
}

void MediumSolver::ignite_at(const Vector3 &p_pos, double p_radius, double p_strength) {
	IVec center = _cell_coord(p_pos);
	int rad = (int)std::ceil(std::max(p_radius, CELL_SIZE) / CELL_SIZE);
	for (int cz = center.z - rad; cz <= center.z + rad; cz++) {
		for (int cy = center.y - rad; cy <= center.y + rad; cy++) {
			for (int cx = center.x - rad; cx <= center.x + rad; cx++) {
				IVec cell{cx, cy, cz};
				Vector3 c = _cell_center(cell);
				double dist = c.distance_to(p_pos);
				if (dist >= p_radius) {
					continue;
				}
				Chunk *chunk = _get_chunk(_chunk_of_cell(cell), false);
				if (chunk == nullptr || !chunk->has_fire) {
					continue;
				}
				IVec local = cell - chunk->coord * CHUNK_CELLS;
				int idx = _idx(local);
				double f = (double)chunk->fuel[(size_t)idx];
				if (f <= FIRE_IGNITE_FUEL) {
					continue;
				}
				double t = dist / std::max(p_radius, 0.001);
				double falloff = 1.0 - smoothstep(0.55, 1.0, t);
				double want = p_strength * falloff * clampd(f * 1.5, 0.3, 1.5);
				if (want > (double)chunk->burn[(size_t)idx]) {
					chunk->burn[(size_t)idx] = (float)clampd(want, 0.0, 3.0);
				}
				chunk->expand_dirty(local);
				chunk->last_injected = _time;
			}
		}
	}
}

Array MediumSolver::get_active_fires() {
	PackedVector3Array positions;
	PackedFloat32Array intensities;
	for (Chunk *chunk : _active) {
		if (!chunk->has_fire) {
			continue;
		}
		for (int cz = 0; cz < 16; cz++) {
			for (int cy = 0; cy < 16; cy++) {
				for (int cx = 0; cx < 16; cx++) {
					int idx = _idx(IVec{cx, cy, cz});
					float b = chunk->burn[(size_t)idx];
					if (b <= 0.04f) {
						continue;
					}
					IVec global = chunk->coord * CHUNK_CELLS + IVec{cx, cy, cz};
					positions.append(_cell_center(global));
					intensities.append(b);
					if (positions.size() >= 8192) {
						Array result;
						result.append(positions);
						result.append(intensities);
						return result;
					}
				}
			}
		}
	}
	Array result;
	result.append(positions);
	result.append(intensities);
	return result;
}

void MediumSolver::_update_fire(Chunk *chunk, double dt) {
	if (!chunk->has_fire) {
		return;
	}
	_ensure_material("smoke_direct");
	std::vector<float> &smoke_arr = chunk->cells["smoke_direct"];
	if (smoke_arr.empty()) {
		smoke_arr.assign(4096, 0.0f);
	}
	// Prefetch neighbor chunks once; _update_fire runs every tick for
	// fire chunks, so per-neighbor _get_chunk calls would dominate.
	static const IVec DIRS[6] = {{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}};
	Chunk *nb_chunks[6];
	for (int i = 0; i < 6; i++) {
		nb_chunks[i] = _get_chunk(chunk->coord + DIRS[i], false);
	}
	IVec origin_cell = chunk->coord * CHUNK_CELLS;
	auto burn_at = [&](const IVec &gc) -> float {
		IVec rel = gc - origin_cell;
		Chunk *c = chunk;
		IVec l = rel;
		if (rel.x < 0 || rel.x > 15 || rel.y < 0 || rel.y > 15 || rel.z < 0 || rel.z > 15) {
			int dir = -1;
			if (rel.x < 0) {
				dir = 1;
				l.x = 15;
			} else if (rel.x > 15) {
				dir = 0;
				l.x = 0;
			} else if (rel.y < 0) {
				dir = 3;
				l.y = 15;
			} else if (rel.y > 15) {
				dir = 2;
				l.y = 0;
			} else if (rel.z < 0) {
				dir = 5;
				l.z = 15;
			} else {
				dir = 4;
				l.z = 0;
			}
			c = nb_chunks[dir];
			if (c == nullptr || c->burn.empty()) {
				return 0.0f;
			}
		}
		return c->burn[(size_t)_idx(l)];
	};
	int fire_count = 0;
	bool any_next = false;
	for (int cz = 0; cz < 16; cz++) {
		for (int cy = 0; cy < 16; cy++) {
			for (int cx = 0; cx < 16; cx++) {
				int idx = _idx(IVec{cx, cy, cz});
				float f = chunk->fuel[(size_t)idx];
				float b = chunk->burn[(size_t)idx];
				if (f <= 0.001f && b <= 0.001f) {
					chunk->fuel_next[(size_t)idx] = 0.0f;
					chunk->burn_next[(size_t)idx] = 0.0f;
					continue;
				}
				IVec gc = chunk->coord * CHUNK_CELLS + IVec{cx, cy, cz};
				float heat = chunk->heat[(size_t)idx];
				if (b < 0.05f && f > FIRE_IGNITE_FUEL && heat > FIRE_IGNITE_HEAT) {
					b = 0.25f;
				}
				double nb = 0.0;
				for (const IVec &d : DIRS) {
					nb += (double)burn_at(gc + d);
				}
				nb /= 6.0;
				double fuel_factor = clampd((double)f * 1.5, 0.0, 1.5);
				double grow = 0.0;
				if (f > 0.12f) {
					grow = dt * FIRE_GROWTH * fuel_factor * (nb > 0.01 ? nb : (heat > FIRE_IGNITE_HEAT ? 0.4 : 0.0));
				}
				double next_f = (double)f - dt * (double)b * FIRE_CONSUME;
				if (b < 0.05f) {
					next_f *= 1.0 - 0.006 * dt;
				}
				next_f = std::max(next_f, 0.0);
				double next_b = (double)b + grow;
				if (next_f <= 0.12) {
					next_b -= dt * 2.0;
				} else {
					next_b -= dt * 0.3 * (1.0 - clampd(nb, 0.0, 1.0));
				}
				next_b = clampd(next_b, 0.0, 3.0);
				chunk->fuel_next[(size_t)idx] = (float)next_f;
				chunk->burn_next[(size_t)idx] = (float)next_b;
				if (next_f > 0.25 || next_b > 0.02) {
					any_next = true;
				}
				if (next_b > 0.04) {
					fire_count++;
					chunk->heat[(size_t)idx] += (float)(dt * next_b * FIRE_HEAT_RATE);
					smoke_arr[(size_t)idx] += (float)(dt * next_b * FIRE_SMOKE_RATE);
					chunk->expand_dirty(IVec{cx, cy, cz});
				}
			}
		}
	}
	chunk->fuel.swap(chunk->fuel_next);
	chunk->burn.swap(chunk->burn_next);
	chunk->fire_cells = fire_count;
	chunk->has_fire = any_next;
}

IVec MediumSolver::_cell_coord(const Vector3 &pos) {
	return IVec{(int)std::floor(pos.x / CELL_SIZE), (int)std::floor(pos.y / CELL_SIZE), (int)std::floor(pos.z / CELL_SIZE)};
}

Vector3 MediumSolver::_cell_center(const IVec &cell) {
	return Vector3((cell.x + 0.5) * CELL_SIZE, (cell.y + 0.5) * CELL_SIZE, (cell.z + 0.5) * CELL_SIZE);
}

IVec MediumSolver::_chunk_of_cell(const IVec &cell) {
	auto floordiv16 = [](int v) {
		return v >= 0 ? v / 16 : -((-v + 15) / 16);
	};
	return IVec{floordiv16(cell.x), floordiv16(cell.y), floordiv16(cell.z)};
}

void MediumSolver::set_sun_direction(const Vector3 &p_dir) {
	if (p_dir.length_squared() > 0.0001) {
		_sun_dir = p_dir.normalized();
	}
}

void MediumSolver::set_volume_omnis(const PackedVector3Array &p_pos, const PackedVector3Array &p_color, const PackedFloat32Array &p_range) {
	_omni_pos.clear();
	_omni_color.clear();
	_omni_range.clear();
	int64_t n = std::min<int64_t>(std::min<int64_t>(p_pos.size(), p_color.size()), std::min<int64_t>(p_range.size(), 8));
	for (int64_t i = 0; i < n; i++) {
		_omni_pos.push_back(p_pos[i]);
		_omni_color.push_back(p_color[i]);
		_omni_range.push_back((double)p_range[i]);
	}
}

static bool _segment_hits_aabb(const AABB &b, const Vector3 &p0, const Vector3 &p1) {
	const double o[3] = { p0.x, p0.y, p0.z };
	const double d[3] = { p1.x - p0.x, p1.y - p0.y, p1.z - p0.z };
	const double mn[3] = { b.position.x, b.position.y, b.position.z };
	const double mx[3] = { b.position.x + b.size.x, b.position.y + b.size.y, b.position.z + b.size.z };
	double tmin = 0.0;
	double tmax = 1.0;
	for (int axis = 0; axis < 3; axis++) {
		if (std::fabs(d[axis]) < 1e-9) {
			if (o[axis] < mn[axis] || o[axis] > mx[axis]) {
				return false;
			}
		} else {
			double inv = 1.0 / d[axis];
			double t1 = (mn[axis] - o[axis]) * inv;
			double t2 = (mx[axis] - o[axis]) * inv;
			if (t1 > t2) {
				double tmp = t1;
				t1 = t2;
				t2 = tmp;
			}
			tmin = std::max(tmin, t1);
			tmax = std::min(tmax, t2);
			if (tmax < tmin) {
				return false;
			}
		}
	}
	return true;
}

Array MediumSolver::get_volume_texture_data(const Vector3 &p_box_min, const Vector3 &p_box_size, int64_t p_resolution) {
	Array result;
	if (p_resolution <= 0) {
		result.append(PackedByteArray());
		result.append(PackedByteArray());
		result.append(PackedByteArray());
		return result;
	}
	int res = (int)p_resolution;
	PackedByteArray out_a;
	PackedByteArray out_b;
	out_a.resize((int64_t)res * res * res * 4);
	out_b.resize((int64_t)res * res * res * 4);
	uint8_t *pa = out_a.ptrw();
	uint8_t *pb = out_b.ptrw();
	double smoke_ext = _ensure_material("smoke").extinction;
	double fog_ext = _ensure_material("fog").extinction;
	double dense_ext = _ensure_material("dense_gas").extinction;
	double carbon_ext = _ensure_material("carbon_tet").extinction;
	Vector3 step(p_box_size.x / res, p_box_size.y / res, p_box_size.z / res);
	IVec cell_min = _cell_coord(p_box_min);
	IVec cell_max = _cell_coord(p_box_min + p_box_size - Vector3(0.001, 0.001, 0.001));
	IVec chunk_min = _chunk_of_cell(cell_min);
	IVec chunk_max = _chunk_of_cell(cell_max);
	auto chan_ptr = [](Chunk *c, const std::string &id) -> const float * {
		auto it = c->cells.find(id);
		return it == c->cells.end() ? nullptr : it->second.data();
	};
	for (int ccz = chunk_min.z; ccz <= chunk_max.z; ccz++) {
		for (int ccy = chunk_min.y; ccy <= chunk_max.y; ccy++) {
			for (int ccx = chunk_min.x; ccx <= chunk_max.x; ccx++) {
				Chunk *chunk = _get_chunk(IVec{ccx, ccy, ccz}, false);
				if (chunk == nullptr) {
					continue;
				}
				const float *a_smoke = chan_ptr(chunk, "smoke");
				const float *a_fog = chan_ptr(chunk, "fog");
				const float *a_dense = chan_ptr(chunk, "dense_gas");
				const float *a_carbon = chan_ptr(chunk, "carbon_tet");
				const float *a_heat = chunk->heat.data();
				std::vector<std::pair<const float *, double>> generic_mats;
				for (auto &kv : chunk->cells) {
					if (kv.first == "smoke" || kv.first == "fog" || kv.first == "dense_gas" || kv.first == "carbon_tet") {
						continue;
					}
					double ext = _ensure_material(kv.first).extinction;
					if (ext > 0.0) {
						generic_mats.push_back(std::make_pair(kv.second.data(), ext));
					}
				}
				Vector3 chunk_origin((double)chunk->coord.x * CHUNK_SIZE, (double)chunk->coord.y * CHUNK_SIZE, (double)chunk->coord.z * CHUNK_SIZE);
				for (int lz = 0; lz < CHUNK_CELLS; lz++) {
					for (int ly = 0; ly < CHUNK_CELLS; ly++) {
						for (int lx = 0; lx < CHUNK_CELLS; lx++) {
							int idx = _idx(IVec{lx, ly, lz});
							if (chunk->solid[(size_t)idx] != 0) {
								continue;
							}
							Vector3 center = chunk_origin + Vector3((lx + 0.5) * CELL_SIZE, (ly + 0.5) * CELL_SIZE, (lz + 0.5) * CELL_SIZE);
							Vector3 rel = center - p_box_min;
							int tx = (int)std::floor(rel.x / step.x);
							int ty = (int)std::floor(rel.y / step.y);
							int tz = (int)std::floor(rel.z / step.z);
							if (tx < 0 || ty < 0 || tz < 0 || tx >= res || ty >= res || tz >= res) {
								continue;
							}
							int64_t cursor = (((int64_t)tz * res + ty) * res + tx) * 4;
							double smoke = a_smoke != nullptr ? (double)a_smoke[(size_t)idx] * smoke_ext : 0.0;
							double fog = a_fog != nullptr ? (double)a_fog[(size_t)idx] * fog_ext : 0.0;
							double dense = a_dense != nullptr ? (double)a_dense[(size_t)idx] * dense_ext : 0.0;
							double heat = (double)a_heat[(size_t)idx];
							double carbon = a_carbon != nullptr ? (double)a_carbon[(size_t)idx] * carbon_ext : 0.0;
							double generic = 0.0;
							for (auto &gm : generic_mats) {
								generic += (double)gm.first[(size_t)idx] * gm.second;
							}
							pa[cursor++] = (uint8_t)(clampd(1.0 - std::exp(-smoke * 0.35), 0.0, 1.0) * 255.0);
							pa[cursor++] = (uint8_t)(clampd(1.0 - std::exp(-fog * 0.35), 0.0, 1.0) * 255.0);
							pa[cursor++] = (uint8_t)(clampd(1.0 - std::exp(-dense * 0.35), 0.0, 1.0) * 255.0);
							pa[cursor++] = (uint8_t)(clampd(1.0 - std::exp(-heat * 0.11), 0.0, 1.0) * 255.0);
							int64_t cursor_b = cursor - 4;
							pb[cursor_b++] = (uint8_t)(clampd(1.0 - std::exp(-carbon * 0.35), 0.0, 1.0) * 255.0);
							pb[cursor_b++] = (uint8_t)(clampd(1.0 - std::exp(-generic * 0.35), 0.0, 1.0) * 255.0);
						}
					}
				}
			}
		}
	}
	// Baked per-voxel lighting texture at half resolution: R = sun visibility
	// (segment vs blocker AABBs), GBA = omni tint (distance-attenuated,
	// occlusion-checked), soft-clamped to 0..1 (decoded x2 in shader).
	int lres = std::max(1, res / 2);
	PackedByteArray out_c;
	out_c.resize((int64_t)lres * lres * lres * 4);
	{
		uint8_t *pc = out_c.ptrw();
		Vector3 lstep(p_box_size.x / lres, p_box_size.y / lres, p_box_size.z / lres);
		auto segment_blocked = [&](const Vector3 &a, const Vector3 &b) {
			for (const AABB &bb : _blockers) {
				if (_segment_hits_aabb(bb, a, b)) {
					return true;
				}
			}
			for (const AABB &bb : _door_blockers) {
				if (_segment_hits_aabb(bb, a, b)) {
					return true;
				}
			}
			return false;
		};
		for (int tz = 0; tz < lres; tz++) {
			for (int ty = 0; ty < lres; ty++) {
				for (int tx = 0; tx < lres; tx++) {
					Vector3 center = p_box_min + Vector3((tx + 0.5) * lstep.x, (ty + 0.5) * lstep.y, (tz + 0.5) * lstep.z);
					Vector3 sun_start = center + _sun_dir * 0.3;
					double sun_vis = segment_blocked(sun_start, sun_start + _sun_dir * 40.0) ? 0.0 : 1.0;
					Vector3 omni = Vector3();
					for (size_t li = 0; li < _omni_pos.size(); li++) {
						double range = _omni_range[li];
						double d = center.distance_to(_omni_pos[li]);
						if (d >= range || d < 0.001) {
							continue;
						}
						if (segment_blocked(center, _omni_pos[li])) {
							continue;
						}
						double att = 1.0 - smoothstep(0.0, range, d);
						att *= att;
						omni += _omni_color[li] * att;
					}
					int64_t cursor = (((int64_t)tz * lres + ty) * lres + tx) * 4;
					pc[cursor++] = (uint8_t)(clampd(sun_vis, 0.0, 1.0) * 255.0);
					pc[cursor++] = (uint8_t)(clampd(omni.x * 0.5, 0.0, 1.0) * 255.0);
					pc[cursor++] = (uint8_t)(clampd(omni.y * 0.5, 0.0, 1.0) * 255.0);
					pc[cursor++] = (uint8_t)(clampd(omni.z * 0.5, 0.0, 1.0) * 255.0);
				}
			}
		}
	}
	result.append(out_a);
	result.append(out_b);
	result.append(out_c);
	return result;
}

} // namespace godot
