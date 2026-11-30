#!/usr/bin/env python3
# Stays Python: it subclasses the Composer of platform/shader-tools/build.py, which is Python until m0ws56x0 ports it.
"""Build the scene-depth fixture shaders with one GL diagnostic probe spliced into the composed sources.

usage: probe_build.py <fixture> <probe>

The fixture folder holds shaders.json. The packages go to <fixture>/assets/shaders,
and <fixture>/composer-probe.json records how many shader sites the probe changed.
"""
import json
from pathlib import Path
import sys

TOOLS = Path(__file__).resolve().parents[4] / 'platform/shader-tools'
sys.path.insert(0, str(TOOLS))
import build as shader_build
from declarations import BuildError

PROBES = ('gpu_product', 'pre_depth', 'zero_to_one', 'depth_fault')


def build(fixture, probe):
    original = shader_build.Composer
    applied = dict(clip=0, depth=0, fixup=0)

    class ProbeComposer(original):
        def template(self, name, replacements, hooks):
            replacements = dict(replacements)
            if name == 'vertex.glsl':
                if probe == 'gpu_product':
                    applied['clip'] += 1
                    replacements['@@CLIP@@'] = 'gl_Position = mvp * world_model * vec4(vertex.position, 1.0);'
                elif probe == 'pre_depth':
                    applied['clip'] += 1
                    self.append('noperspective out float probe_depth;')
                    replacements['@@CLIP@@'] += '\nprobe_depth = gl_Position.z / gl_Position.w;'
                elif probe == 'depth_fault':
                    applied['clip'] += 1
                    self.append('flat out float probe_instanced;')
                    replacements['@@CLIP@@'] += '\nprobe_instanced = ' + ('1.0;' if replacements['@@INSTANCE_INPUTS@@'] else '0.0;')
            return super().template(name, replacements, hooks)

        def append(self, source, path=None):
            if probe == 'zero_to_one':
                applied['fixup'] += source.count('@glsl_options fixup_clipspace')
                source = source.replace('@glsl_options fixup_clipspace', '')
            if source.startswith('@fs ') and self.declaration.get('kind') != 'post':
                if probe == 'pre_depth':
                    source += '\nnoperspective in float probe_depth;'
                elif probe == 'depth_fault':
                    source += '\nflat in float probe_instanced;'
            target = 'selected_depth = gl_FragCoord.z;'
            if target in source and probe == 'pre_depth':
                applied['depth'] += 1
                source = source.replace(target, 'selected_depth = probe_depth;')
            if target in source and probe == 'depth_fault':
                applied['depth'] += 1
                source = source.replace(target, 'selected_depth = gl_FragCoord.z + probe_instanced * 0.00000011920928955078125;')
            return super().append(source, path)

    shader_build.Composer = ProbeComposer
    shader_build.build(fixture / 'shaders.json', fixture / 'assets/shaders', fixture / 'helpers', TOOLS / 'contract-v1')
    required = ('fixup',) if probe == 'zero_to_one' else ('clip',) if probe == 'gpu_product' else ('clip', 'depth')
    if any(applied[name] == 0 for name in required):
        raise BuildError('fixture probe did not replace its expected shader sites')
    (fixture / 'composer-probe.json').write_text(json.dumps(dict(probe=probe, applied=applied), indent=2) + '\n')


def main():
    if len(sys.argv) != 3 or sys.argv[2] not in PROBES:
        print(__doc__.strip(), file=sys.stderr)
        raise SystemExit(2)
    try:
        build(Path(sys.argv[1]).resolve(), sys.argv[2])
    except (BuildError, OSError, ValueError) as error:
        print(error, file=sys.stderr)
        raise SystemExit(1) from error


if __name__ == '__main__':
    main()
