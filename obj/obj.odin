package obj

import "core:os"
import "core:strconv"
import "core:strings"

Attrib :: struct {
	vertices:  [dynamic][3]f32,
	normals:   [dynamic][3]f32,
	texcoords: [dynamic][2]f32,
	colors:    [dynamic][3]f32,
}

// Zero-based. Missing texture coordinates and normals use -1.
Index :: struct {
	vertex_index:   int,
	texcoord_index: int,
	normal_index:   int,
}

Mesh :: struct {
	indices: [dynamic]Index, // Three corners per triangle.
}

Shape :: struct {
	name: string,
	mesh: Mesh,
}

Model :: struct {
	attrib: Attrib,
	shapes: [dynamic]Shape,
}

Parse_Error :: struct {
	line: int, // One-based source line.
	message: string,
}

Error :: union {
	os.Error,
	Parse_Error,
}

destroy :: proc(model: ^Model) {
	for &shape in model.shapes {
		delete(shape.name)
		delete(shape.mesh.indices)
	}
	delete(model.shapes)
	delete(model.attrib.vertices)
	delete(model.attrib.normals)
	delete(model.attrib.texcoords)
	delete(model.attrib.colors)
	model^ = {}
}

load_obj :: proc(path: string) -> (Model, Error) {
	data, err := os.read_entire_file_from_path(path, context.allocator)
	if err != nil {
		return {}, err
	}
	defer delete(data)
	return parse_obj(string(data))
}

// Owns its data independently of source. Call destroy once on success.
parse_obj :: proc(source: string) -> (result: Model, err: Error) {
	model: Model
	defer if err != nil {
		destroy(&model)
	}

	a := &model.attrib
	name: string
	new_shape := true
	line_no := 0
	input := source
	for raw in strings.split_lines_iterator(&input) {
		line_no += 1
		line := raw
		if i := strings.index_byte(line, '#'); i >= 0 {
			line = line[:i]
		}
		tag, _ := strings.fields_iterator(&line)
		switch tag {
		case "o", "g":
			name = strings.trim_space(line)
			new_shape = true
		case "v", "vt", "vn":
			values: [7]f32
			n := 0
			for token in strings.fields_iterator(&line) {
				if n == len(values) {
					err = Parse_Error{line_no, "too many attribute components"}
					return
				}
				value, ok := strconv.parse_f32(token)
				if !ok {
					err = Parse_Error{line_no, "invalid attribute number"}
					return
				}
				values[n] = value
				n += 1
			}
			switch tag {
			case "v":
				if n != 3 && n != 4 && n != 6 && n != 7 {
					err = Parse_Error{line_no, "expected XYZ with optional W or RGB(A)"}
					return
				}
				color := [3]f32{1, 1, 1}
				if n >= 6 {
					color = {values[3], values[4], values[5]}
				}
				append(&a.vertices, [3]f32{values[0], values[1], values[2]})
				append(&a.colors, color)
			case "vn":
				if n != 3 {
					err = Parse_Error{line_no, "expected three normal components"}
					return
				}
				append(&a.normals, [3]f32{values[0], values[1], values[2]})
			case "vt":
				if n < 1 || n > 3 {
					err = Parse_Error{line_no, "expected one to three texture coordinates"}
					return
				}
				append(&a.texcoords, [2]f32{values[0], values[1]})
			}
		case "f":
			if new_shape {
				append(&model.shapes, Shape{name = strings.clone(name)})
				new_shape = false
			}
			mesh := &model.shapes[len(model.shapes)-1].mesh
			first, prev: Index
			count := 0
			for token in strings.fields_iterator(&line) {
				idx, ok := parse_corner(token, a)
				if !ok {
					err = Parse_Error{line_no, "invalid or out-of-range face index"}
					return
				}
				// Triangle fan for convex polygons, preserving winding.
				if count == 0 {
					first = idx
				} else if count >= 2 {
					append(&mesh.indices, first, prev, idx)
				}
				prev = idx
				count += 1
			}
			if count < 3 {
				err = Parse_Error{line_no, "face needs at least three corners"}
				return
			}
		}
	}
	return model, nil
}

@(private)
resolve :: proc(token: string, count: int) -> (int, bool) {
	value, ok := strconv.parse_int(token, 10)
	if !ok || value == 0 || value > count || value < -count {
		return -1, false
	}
	if value < 0 {
		return count + value, true
	}
	return value - 1, true
}

@(private)
parse_corner :: proc(token: string, a: ^Attrib) -> (Index, bool) {
	idx := Index{-1, -1, -1}
	part := token
	slash := strings.index_byte(part, '/')
	if slash >= 0 {
		part = token[:slash]
	}
	v, valid := resolve(part, len(a.vertices))
	idx.vertex_index = v
	if !valid || slash < 0 {
		return idx, valid
	}
	uv := token[slash+1:]
	second := strings.index_byte(uv, '/')
	if second >= 0 {
		n, ok := resolve(uv[second+1:], len(a.normals))
		if !ok {
			return {}, false
		}
		idx.normal_index = n
		uv = uv[:second]
		if uv == "" {
			return idx, true
		}
	}
	t, ok := resolve(uv, len(a.texcoords))
	idx.texcoord_index = t
	return idx, ok
}

