#!/usr/bin/env python3
"""Link MediaKit's original Swift objects on Intel with the macOS 27 SDK.

The SwiftPM partial link loses the FlutterTexture symbol in the relative
protocol reference of ResizableTextureProtocol. The final linker can then
resolve it to a different Objective-C protocol. Use Xcode's own input list
before that partial link. Never modify generated files or the package cache.
"""

from pathlib import Path
import subprocess
import sys
import tempfile


def expand_media_kit(file_list):
    inputs = file_list.read_text().splitlines()
    plugin = [i for i, name in enumerate(inputs) if Path(name).name == 'media_kit_video.o']
    if not plugin:
        return None

    # <intermediates>/Runner.build/<config>/Runner.build/Objects-normal/x86_64
    config = file_list.parents[3]
    if config.parent.name != 'Runner.build':
        raise RuntimeError(f'Unexpected Xcode intermediates path: {file_list}')
    package = config.parent.parent / 'media_kit_video.build' / config.name
    lists = list(package.glob('*.build/Objects-normal/x86_64/media_kit_video.LinkFileList'))
    if len(lists) != 1:
        raise RuntimeError(f'Cannot identify MediaKit Swift inputs under {package}')
    objects = lists[0].read_text().splitlines()
    if not objects or not all(Path(obj).is_file() for obj in objects):
        raise RuntimeError(f'Incomplete Swift objects in {lists[0]}')
    index, = plugin
    return inputs[:index] + objects + inputs[index + 1:]


def link(args):
    clang = ['xcrun', 'clang']
    if '-filelist' not in args or not any(a.startswith('x86_64-apple-macos') for a in args):
        return subprocess.call(clang + args)
    index = args.index('-filelist') + 1
    inputs = expand_media_kit(Path(args[index]))
    if inputs is None:
        return subprocess.call(clang + args)
    with tempfile.NamedTemporaryFile(mode='w', suffix='.LinkFileList') as tmp:
        tmp.write('\n'.join(inputs) + '\n')
        tmp.flush()
        return subprocess.call(clang + args[:index] + [tmp.name] + args[index + 1:])


if __name__ == '__main__':
    sys.exit(link(sys.argv[1:]))
