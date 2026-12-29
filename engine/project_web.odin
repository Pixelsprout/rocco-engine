#+build freestanding
package engine

project_make :: proc(assets_dir: string, order: Project_Order) -> Project_Answer {
	return {problem = .Not_Supported}
}
