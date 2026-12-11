#include "surface_liquid_solver.hpp"

#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
#include <cmath>

namespace godot {

static double clampd(double v, double lo, double hi) {
	return std::max(lo, std::min(hi, v));
}

static double smoothstepd(double from, double to, double x) {
	double t = clampd((x - from) / (to - from), 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}

SurfaceLiquidSolver::SurfaceLiquidSolver() {
}

const SurfaceLiquidSolver::Volume *SurfaceLiquidSolver::_find_volume(int p_volume) const {
	if (p_volume < 0 || p_volume >= (int)_volumes.size()) {
		return nullptr;
	}
	return &_volumes[(size_t)p_volume];
}

SurfaceLiquidSolver::Volume *SurfaceLiquidSolver::_find_volume_mut(int p_volume) {
	if (p_volume < 0 || p_volume >= (int)_volumes.size()) {
		return nullptr;
	}
	return &_volumes[(size_t)p_volume];
}

int SurfaceLiquidSolver::create_volume(const Vector3 &p_min_corner, const Vector3 &p_size, float p_cell_size) {
	Volume v;
	v.min_x = p_min_corner.x;
	v.min_z = p_min_corner.z;
	v.size_x = std::max(p_size.x, 0.01f);
	v.size_z = std::max(p_size.z, 0.01f);
	v.cell = std::max(p_cell_size, 0.005f);
	v.w = std::max(1, (int)std::round(v.size_x / v.cell));
	v.h = std::max(1, (int)std::round(v.size_z / v.cell));
	v.cells.assign((size_t)v.w * (size_t)v.h * 4u, 0.0f);
	v.next_cells.assign((size_t)v.w * (size_t)v.h * 4u, 0.0f);
	v.active = false;
	_volumes.push_back(std::move(v));
	return (int)_volumes.size() - 1;
}

int SurfaceLiquidSolver::volume_at(const Vector3 &p_pos) const {
	for (int i = 0; i < (int)_volumes.size(); i++) {
		const Volume &v = _volumes[(size_t)i];
		if (p_pos.x >= v.min_x && p_pos.x < v.min_x + v.size_x && p_pos.z >= v.min_z && p_pos.z < v.min_z + v.size_z) {
			return i;
		}
	}
	return -1;
}

int SurfaceLiquidSolver::volume_width(int p_volume) const {
	const Volume *v = _find_volume(p_volume);
	return v != nullptr ? v->w : 0;
}

int SurfaceLiquidSolver::volume_height(int p_volume) const {
	const Volume *v = _find_volume(p_volume);
	return v != nullptr ? v->h : 0;
}

void SurfaceLiquidSolver::splat(int p_volume, const Vector3 &p_pos, int p_channel, float p_amount, float p_radius) {
	Volume *v = _find_volume_mut(p_volume);
	if (v == nullptr || p_channel < 0 || p_channel >= 4 || p_amount == 0.0f) {
		return;
	}
	float radius = std::max(p_radius, v->cell);
	v->active = true;
	int x0 = std::max(0, (int)std::floor((p_pos.x - radius - v->min_x) / v->cell));
	int x1 = std::min(v->w - 1, (int)std::floor((p_pos.x + radius - v->min_x) / v->cell));
	int z0 = std::max(0, (int)std::floor((p_pos.z - radius - v->min_z) / v->cell));
	int z1 = std::min(v->h - 1, (int)std::floor((p_pos.z + radius - v->min_z) / v->cell));
	for (int cz = z0; cz <= z1; cz++) {
		for (int cx = x0; cx <= x1; cx++) {
			float center_x = v->min_x + ((float)cx + 0.5f) * v->cell;
			float center_z = v->min_z + ((float)cz + 0.5f) * v->cell;
			double d = std::hypot((double)center_x - p_pos.x, (double)center_z - p_pos.z);
			if (d >= (double)radius) {
				continue;
			}
			double falloff = 1.0 - smoothstepd(0.55, 1.0, d / (double)radius);
			if (falloff <= 0.0) {
				continue;
			}
			size_t idx = ((size_t)cz * (size_t)v->w + (size_t)cx) * 4u + (size_t)p_channel;
			float next = v->cells[idx] + p_amount * (float)falloff;
			v->cells[idx] = next > 0.0f ? next : 0.0f;
		}
	}
}

double SurfaceLiquidSolver::sample(int p_volume, const Vector3 &p_pos, int p_channel) const {
	const Volume *v = _find_volume(p_volume);
	if (v == nullptr || p_channel < 0 || p_channel >= 4) {
		return 0.0;
	}
	double gx = (p_pos.x - v->min_x) / v->cell - 0.5;
	double gz = (p_pos.z - v->min_z) / v->cell - 0.5;
	int x0 = (int)std::floor(gx);
	int z0 = (int)std::floor(gz);
	double fx = gx - (double)x0;
	double fz = gz - (double)z0;
	double total = 0.0;
	for (int sz = 0; sz < 2; sz++) {
		for (int sx = 0; sx < 2; sx++) {
			int cx = std::min(std::max(x0 + sx, 0), v->w - 1);
			int cz = std::min(std::max(z0 + sz, 0), v->h - 1);
			double wgt = (sx == 1 ? fx : 1.0 - fx) * (sz == 1 ? fz : 1.0 - fz);
			size_t idx = ((size_t)cz * (size_t)v->w + (size_t)cx) * 4u + (size_t)p_channel;
			total += (double)v->cells[idx] * wgt;
		}
	}
	return total;
}

double SurfaceLiquidSolver::sample_at(const Vector3 &p_pos, int p_channel) const {
	int vol = volume_at(p_pos);
	if (vol < 0) {
		return -1.0;
	}
	return sample(vol, p_pos, p_channel);
}

void SurfaceLiquidSolver::tick(double p_dt, const PackedFloat32Array &p_evap_rates, double p_diffusion) {
	double mix = clampd(p_diffusion * p_dt, 0.0, 0.45);
	// Evaporation decay is constant per channel for the whole tick;
	// computing exp() once here (instead of per cell) is the difference
	// between 4 exp calls and ~1.5M per tick.
	double decay[4];
	for (int ch = 0; ch < 4; ch++) {
		decay[ch] = ch < p_evap_rates.size() ? std::exp(-(double)p_evap_rates[ch] * p_dt) : 1.0;
	}
	for (Volume &v : _volumes) {
		if (v.cells.empty() || !v.active) {
			continue;
		}
		if (v.next_cells.size() != v.cells.size()) {
			v.next_cells.assign(v.cells.size(), 0.0f);
		}
		std::vector<float> &next = v.next_cells;
		double max_value = 0.0;
		for (int cz = 0; cz < v.h; cz++) {
			for (int cx = 0; cx < v.w; cx++) {
				int xl = std::max(cx - 1, 0);
				int xr = std::min(cx + 1, v.w - 1);
				int zd = std::max(cz - 1, 0);
				int zu = std::min(cz + 1, v.h - 1);
				size_t base = ((size_t)cz * (size_t)v.w + (size_t)cx) * 4u;
				size_t il = ((size_t)cz * (size_t)v.w + (size_t)xl) * 4u;
				size_t ir = ((size_t)cz * (size_t)v.w + (size_t)xr) * 4u;
				size_t idn = ((size_t)zd * (size_t)v.w + (size_t)cx) * 4u;
				size_t iup = ((size_t)zu * (size_t)v.w + (size_t)cx) * 4u;
				for (int ch = 0; ch < 4; ch++) {
					double old_v = (double)v.cells[base + (size_t)ch];
					double avg = 0.25 * ((double)v.cells[il + (size_t)ch] + (double)v.cells[ir + (size_t)ch] + (double)v.cells[idn + (size_t)ch] + (double)v.cells[iup + (size_t)ch]);
					double nv = (old_v + (avg - old_v) * mix) * decay[ch];
					if (nv > max_value) {
						max_value = nv;
					}
					next[base + (size_t)ch] = nv > 0.0 ? (float)nv : 0.0f;
				}
			}
		}
		v.cells.swap(next);
		if (max_value < 0.0001) {
			v.active = false;
		}
	}
}

PackedByteArray SurfaceLiquidSolver::get_texture_bytes(int p_volume, float p_scale) const {
	const Volume *v = _find_volume(p_volume);
	PackedByteArray out;
	if (v == nullptr) {
		return out;
	}
	out.resize((int64_t)v->cells.size());
	uint8_t *ptr = out.ptrw();
	float scale = p_scale > 0.0f ? p_scale : 1.0f;
	for (size_t i = 0; i < v->cells.size(); i++) {
		double b = clampd((double)v->cells[i] * (double)scale, 0.0, 255.0);
		ptr[i] = (uint8_t)std::lround(b);
	}
	return out;
}

void SurfaceLiquidSolver::restore_quantized(int p_volume, const PackedByteArray &p_bytes, float p_scale) {
	Volume *v = _find_volume_mut(p_volume);
	if (v == nullptr || p_bytes.size() != (int64_t)v->cells.size()) {
		return;
	}
	float scale = p_scale > 0.0f ? p_scale : 1.0f;
	const uint8_t *ptr = p_bytes.ptr();
	for (size_t i = 0; i < v->cells.size(); i++) {
		v->cells[i] = (float)ptr[i] / scale;
	}
	v->active = true;
}

void SurfaceLiquidSolver::_bind_methods() {
	ClassDB::bind_method(D_METHOD("create_volume", "min_corner", "size", "cell_size"), &SurfaceLiquidSolver::create_volume);
	ClassDB::bind_method(D_METHOD("volume_at", "pos"), &SurfaceLiquidSolver::volume_at);
	ClassDB::bind_method(D_METHOD("volume_width", "volume"), &SurfaceLiquidSolver::volume_width);
	ClassDB::bind_method(D_METHOD("volume_height", "volume"), &SurfaceLiquidSolver::volume_height);
	ClassDB::bind_method(D_METHOD("splat", "volume", "pos", "channel", "amount", "radius"), &SurfaceLiquidSolver::splat);
	ClassDB::bind_method(D_METHOD("sample", "volume", "pos", "channel"), &SurfaceLiquidSolver::sample);
	ClassDB::bind_method(D_METHOD("sample_at", "pos", "channel"), &SurfaceLiquidSolver::sample_at);
	ClassDB::bind_method(D_METHOD("tick", "dt", "evap_rates", "diffusion"), &SurfaceLiquidSolver::tick);
	ClassDB::bind_method(D_METHOD("get_texture_bytes", "volume", "scale"), &SurfaceLiquidSolver::get_texture_bytes);
	ClassDB::bind_method(D_METHOD("restore_quantized", "volume", "bytes", "scale"), &SurfaceLiquidSolver::restore_quantized);
}

} // namespace godot
