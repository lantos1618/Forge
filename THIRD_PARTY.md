# Third-party notices

## WebGPU

Forge uses the [Dawn Node binding](https://github.com/dawn-gpu/node-webgpu) and [WebGPU types](https://github.com/gpuweb/types) from npm. The lockfile pins both. Keep the notices supplied with those packages when distributing their binaries or declarations, including `node_modules/webgpu/LICENSE.md` for Dawn and Tint.

## Engine spectrum reference

The overlay and [comparison plot](docs/engine.md) use spectral data derived from [WWS Lawnmower.ogg](https://commons.wikimedia.org/wiki/File:WWS_Lawnmower.ogg), recorded by Leena Ahonen for Work With Sounds / Werstas on 14 June 2015. The 48–51 s excerpt was mixed to mono, resampled, windowed, averaged and converted to relative spectral power. The source and derived reference data are available under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Forge synthesizes the exhaust sound independently.

## Jolt Physics 5.3.0

Forge links [Jolt Physics](https://github.com/jrouwe/JoltPhysics/tree/v5.3.0) into the native 3D solver. The Make and CMake builds verify the source archive against SHA-256 `e7f9621e480646c434150e1fbe3a9410f4ec4b04ffe54791e0678326b741b918` before extraction.

For an offline build, place the [release source archive](https://codeload.github.com/jrouwe/JoltPhysics/tar.gz/refs/tags/v5.3.0) at `build/deps/JoltPhysics-v5.3.0.tar.gz`. Forge includes the MIT licence in `Forge.app/Contents/Resources/Jolt-LICENSE.txt`. Keep a copy with any separately distributed binaries that include Jolt.

### MIT licence

Copyright 2021 Jorrit Rouwe

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
