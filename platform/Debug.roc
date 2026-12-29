import Vocabulary exposing [Rgba, Vec3]

## Builds the `debug` field of a Scene: lines, text and Collider wireframes
## that show what a game computes.
Debug := [].{

	## No lines, no text and no Collider wireframes.
	off : Vocabulary.Debug
	off = { lines: [], texts: [], colliders: Bool.False }

	## A line between two world points that surfaces in front of it hide.
	line : Vec3, Vec3, Rgba -> Vocabulary.DebugLine
	line = |from, to, color| { from, to, color, depth: Tested }

	## A line between two world points that draws on top of the 3D view.
	line_on_top : Vec3, Vec3, Rgba -> Vocabulary.DebugLine
	line_on_top = |from, to, color| { from, to, color, depth: OnTop }

	## A string centred on a world point, with a size in logical pixels.
	text : Vec3, Str, F32, Rgba -> Vocabulary.DebugText
	text = |pos, str, size, color| { str, pos, size, color }
}

origin : Vec3
origin = { x: 0.0, y: 0.0, z: 0.0 }

up : Vec3
up = { x: 0.0, y: 1.0, z: 0.0 }

red : Rgba
red = { r: 1.0, g: 0.0, b: 0.0, a: 1.0 }

expect Debug.off == { lines: [], texts: [], colliders: Bool.False }
expect Debug.line(origin, up, red) == { from: origin, to: up, color: red, depth: Tested }
expect Debug.line_on_top(origin, up, red) == { from: origin, to: up, color: red, depth: OnTop }
expect Debug.text(up, "door", 14.0, red) == { str: "door", pos: up, size: 14.0, color: red }
