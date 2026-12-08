# Pixel3D Workspace for Pixelorama (v3.2)

Install: drop `Pixel3D.pck` on Pixelorama (or Edit > Preferences > Extensions > Add extension), enable, restart.
The file name must stay `Pixel3D.pck`. Open it from the **Pixel3D** menu (before View).

## Getting models in
- **Open…** takes a `.pixel3d` model *or any 3D file*; **Import…** adds a 3D file to the scene.
  Formats: OBJ(+MTL), GLB / glTF, FBX (if your Pixelorama build supports it), MagicaVoxel `.vox`.
- **Add from library…**: Tree, House, Treasure chest, Robot, Tower, Mushroom.
- Primitives: Box, Wedge, Cylinder, Cone, Pyramid, Sphere.

## Modeling
Tools Q/W/E/R, Shift/Ctrl multi-select, 4 views (V), merge, face extrude / intrude / inset, paint faces,
**boolean Add / Subtract / Intersect** between parts (the last part you select is the base),
snap grid, undo/redo, autosave. **Rename**: double-click an object in the list, press F2, or the Rename button.

## Textures & normal maps (Texture tab)
Built-in textures, load an image, or take the *current Pixelorama cel* as a texture. Projected blocky from the
nearest axis so it works on every shape. Normal map: load one, take it from a cel, or generate a bump map from the
texture. The normal map changes the light bands and is written into the Normals pass.

## Animation (Anim tab)
- 10 built-in motions: Turntable, Bounce, Hop (squash), Wobble, Float, Breathe, Shake, Walk bob, Ripple, Limb swing.
- Load an animated glTF / GLB / FBX: its clips are baked (skeletons included) into frames. Pick a clip, Bake, Play (Space).
- **Directions**: export from 1, 4 or 8 camera directions. **Save sprite sheet…** writes one PNG (rows = directions,
  columns = frames), a matching `_normals.png` normal-map sheet (optional) and a `.json` with the layout.
  With no animation set it writes a static 4/8-direction sheet.
- Also: timeline (layer per object, frames direction by direction) and new project.

## Pixelorama integration
- **→ Pixelorama** (top bar / Output tab): **one Pixelorama layer per object**, named after the object.
  Click again to update the same layers (renames carry over; deleted objects' layers are marked "(removed)").
  **Live** keeps them updated while you model.
- Layer modes: visible pixels (stack = final image), whole objects (for retouching), or a single merged layer.
- Extra hidden layers: **Normals, Depth, Flat colours, Outline**.
- The model is stored in the first layer's custom data (saved in the .pxo): "Load model from a Pixelorama layer".
- Replace current cel, new project, turntable (N directions) -> timeline / project, PNG, sprite sheet.

## Files
**Save** (Ctrl+S) writes the current `.pixel3d` file, **Save As…** (Ctrl+Shift+S) picks a new name; the window title shows the
file name and a `*` when there are unsaved changes. New / Open / closing the window ask before discarding changes.

## Light (Style tab)
- **Light source**: Directional (sun) or Point light with range. Drag the light icon in any 3D view, or use the Direction
  presets / Azimuth / Elevation / Position. "Follows the camera" keeps the light fixed relative to the render camera
  (turntables keep the same lighting); turn it off to fix the light in the world.
- **Light colour** and **Shadow colour** tint the highlight and shadow bands; **Balance** shifts the image toward light or shadow.
- **Dither light** and **Dither shadow** are separate ordered dithers: one on the transitions toward the highlights, one toward the shadows.

## Look
Presets (Clean, Retro 4-tone, Flat, Selective outline, Soft shading, Dithered) + save/load your own `.p3dlook`;
band shading, hue shift, dithering, outer / selective / inner outlines, snap to the Pixelorama palette.

## Blender
Export OBJ + MTL or GLB (one object per part, colours as materials). Import OBJ / GLB / glTF back.
Textures and normal maps are not exported (colours only).

## Building the .pck
Open the project in Godot 4 (same major version as your Pixelorama build), then
**Project > Export > Add… > Export PCK/ZIP**, include `src/Extensions/Pixel3D/*`, and export as `Pixel3D.pck`.

## License
MIT, see `LICENSE`.
