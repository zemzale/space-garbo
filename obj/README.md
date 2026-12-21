# OBJ geometry for Learn WebGPU

Import with `import "obj"` from the project root. With `core:fmt` and the
project's existing `VertexAttributes`, the tutorial's expanded vertex loop is:

```odin
read_vertices :: proc(path: string) -> ([dynamic]VertexAttributes, bool) {
	model, err := obj.load_obj(path)
	if err != nil {
		fmt.println(path, err)
		return nil, false
	}
	defer obj.destroy(&model)

	a := &model.attrib
	vertices: [dynamic]VertexAttributes
	for &shape in model.shapes {
		for idx in shape.mesh.indices {
			v := VertexAttributes{
				position = a.vertices[idx.vertex_index],
				color    = a.colors[idx.vertex_index],
			}
			if idx.normal_index >= 0 {
				v.normal = a.normals[idx.normal_index]
			}
			append(&vertices, v)
		}
	}
	return vertices, true
}
```

The caller owns the returned array. Use `delete(vertices)` after upload.
This produces three vertices per triangle for a non-indexed draw. For indexed
drawing, use the entire `obj.Index` as a map key when building GPU indices.

- Errors are `nil` on success, `os.Error` for file failures, or `obj.Parse_Error` with a line and message for invalid input.
- `obj.parse_obj(source)` accepts a string and returns the same model and error.
  Destroy the model once with the same context allocator used to load it.
- Attributes are vectors, so use the indices directly. Missing normals and UVs
  have index -1. Missing colors default to white. UVs are in
  `a.texcoords[idx.texcoord_index]`. No axis swaps or UV flips are applied.
- Each object or group with faces becomes a shape. Faces may use relative
  indices. Convex polygons are triangulated as a fan. Triangulate concave
  polygons before export. Only previously defined attributes are supported.
- Materials, smoothing groups, lines and points are ignored. Normals are
  never generated. A file with no faces yields no shapes.

Run `odin test obj` from the project root.
