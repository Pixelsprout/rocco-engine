import Vocabulary

## Gives the default `debug` field of a Scene.
Debug := [].{

	## No lines, no text and no Collider wireframes.
	off : Vocabulary.Debug
	off = { lines: [], texts: [], colliders: Bool.False }
}

## The off value draws nothing, so a Scene can start from it.
expect Debug.off == { lines: [], texts: [], colliders: Bool.False }
