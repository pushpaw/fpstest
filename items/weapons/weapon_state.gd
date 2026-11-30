class_name WeaponState
extends RefCounted
## Runtime state for one weapon instance: magazine, cooldowns, and reload timing.
## This is an API layer for a future weapon controller; it does not fire rays or
## apply damage yet.

var definition: WeaponDefinition
var magazine_ammo: int = 0

var _next_primary_time: float = -INF
var _next_secondary_time: float = -INF
var _next_melee_time: float = -INF
var _reloading: bool = false
var _reload_end_time: float = -INF

func setup(weapon: WeaponDefinition, fill_magazine: bool = true) -> void:
	definition = weapon
	_next_primary_time = -INF
	_next_secondary_time = -INF
	_next_melee_time = -INF
	_reloading = false
	_reload_end_time = -INF
	if definition != null and definition.uses_magazine() and fill_magazine:
		magazine_ammo = maxi(definition.magazine_size, 0)
	else:
		magazine_ammo = 0

func get_ammo_in_magazine() -> int:
	return magazine_ammo

func get_magazine_size() -> int:
	return definition.magazine_size if definition != null else 0

func get_ammo_in_reserve(inventory: Inventory) -> int:
	if definition == null or definition.ammo_item == null or inventory == null:
		return 0
	return inventory.count_definition(definition.ammo_item)

func is_reloading() -> bool:
	return _reloading

func get_reload_remaining(now: float) -> float:
	if not _reloading:
		return 0.0
	return maxf(_reload_end_time - now, 0.0)

func can_reload(inventory: Inventory) -> bool:
	if definition == null or not definition.uses_magazine() or _reloading:
		return false
	if magazine_ammo >= definition.magazine_size:
		return false
	if definition.ammo_item == null:
		return false
	return get_ammo_in_reserve(inventory) > 0

## Start a reload. The future controller should call process() each tick so the
## reload can finish after reload_time.
func reload(now: float, inventory: Inventory) -> bool:
	if not can_reload(inventory):
		return false
	_reloading = true
	_reload_end_time = now + maxf(definition.reload_time, 0.0)
	if definition.reload_time <= 0.0:
		_complete_reload(inventory)
	return true

func process(now: float, inventory: Inventory) -> bool:
	if not _reloading:
		return false
	if now < _reload_end_time:
		return false
	_complete_reload(inventory)
	return true

func cancel_reload() -> void:
	_reloading = false
	_reload_end_time = -INF

func primary_attack(now: float, inventory: Inventory) -> bool:
	if definition == null or definition.primary_attack == null or _reloading:
		return false
	if now < _next_primary_time:
		return false
	if not _consume_attack_ammo(definition.primary_attack, inventory):
		return false
	_next_primary_time = now + definition.primary_attack.cooldown
	return true

func secondary_attack(now: float, inventory: Inventory) -> bool:
	if definition == null or definition.secondary_attack == null or _reloading:
		return false
	if now < _next_secondary_time:
		return false
	if not _consume_attack_ammo(definition.secondary_attack, inventory):
		return false
	_next_secondary_time = now + definition.secondary_attack.cooldown
	return true

## Melee is allowed during a reload; it only obeys its own cooldown.
func melee_attack(now: float) -> bool:
	if definition == null or definition.melee_attack == null:
		return false
	if now < _next_melee_time:
		return false
	_next_melee_time = now + definition.melee_attack.cooldown
	return true

func set_magazine_ammo(value: int) -> void:
	magazine_ammo = clampi(value, 0, get_magazine_size())

func _consume_attack_ammo(attack: WeaponAttack, inventory: Inventory) -> bool:
	if attack.ammo_cost <= 0:
		return true
	match definition.ammo_mode:
		WeaponDefinition.AmmoMode.MAGAZINE:
			if magazine_ammo < attack.ammo_cost:
				return false
			magazine_ammo -= attack.ammo_cost
			return true
		WeaponDefinition.AmmoMode.INVENTORY:
			return _consume_inventory_ammo(definition.ammo_item, attack.ammo_cost, inventory)
		_:
			return true

func _complete_reload(inventory: Inventory) -> void:
	_reloading = false
	_reload_end_time = -INF
	var missing := maxi(definition.magazine_size - magazine_ammo, 0)
	if missing <= 0:
		return
	var wanted := mini(definition.get_reload_batch(missing), missing)
	var available := get_ammo_in_reserve(inventory)
	var amount := mini(wanted, available)
	if amount <= 0:
		return
	if _consume_inventory_ammo(definition.ammo_item, amount, inventory):
		magazine_ammo += amount

func _consume_inventory_ammo(item: ItemDefinition, amount: int, inventory: Inventory) -> bool:
	if amount <= 0:
		return true
	if item == null or inventory == null:
		return false
	if inventory.count_definition(item) < amount:
		return false
	var remaining := amount
	for stack in inventory.find_definition(item):
		if remaining <= 0:
			break
		var take := mini(stack.quantity, remaining)
		inventory.remove_item(stack, take)
		remaining -= take
	return remaining == 0
