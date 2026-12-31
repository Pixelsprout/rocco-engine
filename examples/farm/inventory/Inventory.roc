import ui.Button
import ui.Ui
import ui.Widget

## The seeds of the person and the kind that they chose. The parent names the
## kinds.
Inventory(item) :: { slots : List(Slot(item)), chosen : item }.{

	## `id` is the Panel id of the button that shows the kind.
	Slot(item) : { item : item, name : Str, id : U64, count : U64 }

	## The most seeds of one kind.
	limit : U64
	limit = 9

	init : { slots : List(Slot(item)), chosen : item } -> Inventory(item)
	init = |start| Inventory.{ slots: start.slots, chosen: start.chosen }

	chosen : Inventory(item) -> item
	chosen = |inventory| inventory.chosen

	## The seeds of a kind. A kind that the Inventory does not know has none.
	count : Inventory(item), item -> U64 where [item.is_eq : item, item -> Bool]
	count = |inventory, item| (inventory.slots.find_first(|slot| slot.item == item).map_ok(|slot| slot.count)) ?? 0

	## An unknown kind changes nothing.
	choose : Inventory(item), item -> Inventory(item) where [item.is_eq : item, item -> Bool]
	choose = |inventory, item| if (inventory.slots.any(|slot| slot.item == item)) { ..inventory, chosen: item } else inventory

	## Takes one seed.
	take : Inventory(item), item -> Try(Inventory(item), [NoSeeds]) where [item.is_eq : item, item -> Bool]
	take = |inventory, item| match inventory.slots.find_first_index(|slot| slot.item == item and slot.count > 0) {
		Ok(index) => Ok(change(inventory, { index, update: |held| held - 1 }))
		Err(NotFound) => Err(NoSeeds)
	}

	## Adds all of `count` or none of them. An unknown kind has no room.
	add : Inventory(item), { item : item, count : U64 } -> Try(Inventory(item), [Full]) where [item.is_eq : item, item -> Bool]
	add = |inventory, seeds| match inventory.slots.find_first_index(|slot| slot.item == seeds.item and slot.count + seeds.count <= limit) {
		Ok(index) => Ok(change(inventory, { index, update: |held| held + seeds.count }))
		Err(NotFound) => Err(Full)
	}

	## The seed bar: one button for each kind, with a border on the chosen one.
	view : Inventory(item), { buttons : Button, theme : Ui.Theme } -> Ui.Node where [item.is_eq : item, item -> Bool]
	view = |inventory, { buttons, theme }| {
		slot_view = |slot| {
			state = if (slot.item == inventory.chosen) Chosen else Idle
			Panel(
				buttons.choice({ id: slot.id, width: Fixed(170.0), theme: Button.themed(theme, Raised), state }),
				[Widget.label(theme, "${slot.name}: ${slot.count.to_str()}")],
			)
		}
		Panel({ ..Ui.default_panel, gap: 10.0 }, inventory.slots.map(slot_view))
	}

	is_eq : _
}

change : Inventory(item), { index : U64, update : U64 -> U64 } -> Inventory(item)
change = |inventory, { index, update }| match inventory.slots.update(index, |slot| { ..slot, count: update(slot.count) }) {
	Ok(slots) => { ..inventory, slots }
	Err(OutOfBounds) => crash "Inventory.change: the index came from the same list"
}

TestItem : [Leek, Bean, Rock]

start : Inventory(TestItem)
start = Inventory.init({
	slots: [{ item: Leek, name: "Leek", id: 1, count: 3 }, { item: Bean, name: "Bean", id: 2, count: 1 }],
	chosen: Leek,
})

counts : Inventory(TestItem) -> List(U64)
counts = |inventory| [inventory.count(Leek), inventory.count(Bean)]

## Choose: write what you read.
expect start.choose(start.chosen()) == start

## Choose: read what you wrote.
expect start.choose(Bean).chosen() == Bean

## Choose: the last write wins.
expect start.choose(Bean).choose(Leek) == start.choose(Leek)

## Choose: a write stays in its field.
expect counts(start.choose(Bean)) == counts(start)

## Choose: a missing target changes nothing.
expect start.choose(Rock) == start

## An accepted take or add shows in the count of its own kind only.
expect start.take(Leek).map_ok(counts) == Ok([2, 1])
expect start.add({ item: Bean, count: 2 }).map_ok(counts) == Ok([3, 3])

## A take does not move the choice.
expect start.take(Bean).map_ok(Inventory.chosen) == Ok(Leek)

## An add of the other kind does not move it either.
expect start.add({ item: Bean, count: 2 }).map_ok(Inventory.chosen) == Ok(Leek)

## The last seed can go, and then there is none to take.
expect match start.take(Bean) {
	Ok(spent) => spent.count(Bean) == 0 and spent.take(Bean) == Err(NoSeeds)
	Err(NoSeeds) => False
}

## Nine seeds fit. A tenth does not, and part of an add never goes in.
expect start.add({ item: Leek, count: 6 }).map_ok(counts) == Ok([9, 1])
expect start.add({ item: Leek, count: 7 }) == Err(Full)

## An unknown kind has no seeds and no room.
expect start.take(Rock) == Err(NoSeeds) and start.add({ item: Rock, count: 1 }) == Err(Full)

## A take and an add of one seed give the same Inventory.
expect start.take(Leek).map_ok(|spent| spent.add({ item: Leek, count: 1 })) == Ok(Ok(start))

## The seed bar shows the name and the count of each kind under its id.
expect match start.view({ buttons: Button.idle, theme: Ui.dark }) {
	Panel(_, [Panel(leek, [Text(leek_label)]), Panel(bean, [Text(bean_label)])]) =>
		(leek.id, bean.id) == (1, 2) and (leek_label.str, bean_label.str) == ("Leek: 3", "Bean: 1") and leek.border != bean.border
	_ => False
}
