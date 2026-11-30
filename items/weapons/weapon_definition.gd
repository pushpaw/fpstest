class_name WeaponDefinition
extends ItemDefinition
## Declarative weapon data. A weapon is still an ItemDefinition, so inventory,
## equipment, and viewmodel code can treat it like any other item.

enum AmmoMode { NONE, INFINITE, MAGAZINE, INVENTORY }
enum ReloadMode { SINGLE, BURST, FULL }

@export_group("Ammo")
## NONE/INFINITE never consume ammo. MAGAZINE uses a magazine. INVENTORY consumes
## ammo items directly without a magazine.
@export var ammo_mode: AmmoMode = AmmoMode.MAGAZINE
## The inventory item consumed by reloads or direct-fire weapons.
@export var ammo_item: ItemDefinition
@export_range(0, 999, 1) var magazine_size: int = 12

@export_group("Reload")
@export var reload_mode: ReloadMode = ReloadMode.FULL
## Used by BURST. SINGLE loads one, FULL fills the magazine.
@export_range(1, 999, 1) var reload_quantity: int = 2
@export_range(0.0, 30.0, 0.01) var reload_time: float = 1.5

@export_group("Attacks")
@export var primary_attack: WeaponAttack
@export var secondary_attack: WeaponAttack
@export var melee_attack: WeaponAttack

func uses_magazine() -> bool:
	return ammo_mode == AmmoMode.MAGAZINE

func uses_inventory_ammo() -> bool:
	return ammo_item != null and (ammo_mode == AmmoMode.INVENTORY or ammo_mode == AmmoMode.MAGAZINE)

func has_infinite_ammo() -> bool:
	return ammo_mode == AmmoMode.NONE or ammo_mode == AmmoMode.INFINITE

func requires_ammo() -> bool:
	return ammo_mode == AmmoMode.MAGAZINE or ammo_mode == AmmoMode.INVENTORY

## How many rounds one reload attempt wants to insert, given the missing space.
func get_reload_batch(missing: int) -> int:
	match reload_mode:
		ReloadMode.SINGLE:
			return 1
		ReloadMode.BURST:
			return maxi(reload_quantity, 1)
		ReloadMode.FULL:
			return missing
	return missing
