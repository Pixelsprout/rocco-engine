package engine

import "system"

// Bit 63 marks the id of a placed Prefab's node, so no typed id may set it.
RESERVED_ID_BIT :: u64(1) << 63

Id_Kind :: enum u8 {
	Draw,
	Group,
	Collider,
	Speaker,
	Emitter,
	Panel,
}

Id_Kinds :: bit_set[Id_Kind]

// Logs the first typed id of each kind that sets bit 63. It takes the nodes
// that the game wrote, because the expanded Prefabs set the bit rightly.
reserved_ids_check :: proc(logged: ^Id_Kinds, nodes: []Node, ui: []Element) {
	for &node in nodes {
		reserved_node_check(logged, &node)
	}
	for &element in ui {
		reserved_element_check(logged, &element)
	}
}

@(private = "file")
reserved_node_check :: proc(logged: ^Id_Kinds, node: ^Node) {
	switch node.tag {
	case .Draw:
		reserved_id_check(logged, .Draw, node.payload.draw.id)
	case .Collider:
		reserved_id_check(logged, .Collider, node.payload.collider.id)
	case .Speaker:
		reserved_id_check(logged, .Speaker, node.payload.speaker.id)
	case .Emitter:
		reserved_id_check(logged, .Emitter, node.payload.emitter.id)
	case .Group:
		reserved_id_check(logged, .Group, node.payload.group._0.id)
		reserved_ids_check(logged, group_children(&node.payload.group), nil)
	case .Attach:
		reserved_ids_check(logged, attach_children(&node.payload.attach), nil)
	case .Prefab:
		changes := node.payload.prefab.changes
		for &change in changes.elements[:changes.length] {
			if change.tag == .Replace {
				reserved_node_check(logged, &change.payload.replace._1)
			}
		}
	case .Light, .Scatter:
	}
}

@(private = "file")
reserved_element_check :: proc(logged: ^Id_Kinds, element: ^Element) {
	if element.tag != .Panel {
		return
	}
	panel := &element.payload.panel
	reserved_id_check(logged, .Panel, panel._0.id)
	reserved_ids_check(logged, nil, panel._1.elements[:panel._1.length])
}

@(private = "file")
reserved_id_check :: #force_inline proc(logged: ^Id_Kinds, kind: Id_Kind, id: u64) {
	if id & RESERVED_ID_BIT == 0 || kind in logged {
		return
	}
	logged^ += {kind}
	system.eprintfln("%v id %v sets bit 63, which only the ids of placed Prefab nodes set", kind, id)
}
