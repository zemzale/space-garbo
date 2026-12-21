package obj

import "core:testing"
import "core:os"
import "core:fmt"

@(test)
quad :: proc(t: ^testing.T) {
	model, err := parse_obj(`
o Test plane
v 0 0 0 1 0 0
v 1 0 0
v 1 1 0
v 0 1 0
vn 0 0 1
vt 0 0
vt 1 0
f -4/2/1 -3/1/1 -2/2/1 -1/1/1 # quad
g More
f 1//1 2/1 3
`)
	defer destroy(&model)
	testing.expect(t, err == nil)
	if !testing.expect_value(t, len(model.shapes), 2) {return}
	testing.expect_value(t, model.shapes[0].name, "Test plane")
	testing.expect_value(t, model.shapes[1].name, "More")
	testing.expect_value(t, model.attrib.colors[0], [3]f32{1, 0, 0})
	testing.expect_value(t, model.attrib.colors[1], [3]f32{1, 1, 1})
	corners := model.shapes[0].mesh.indices
	if !testing.expect_value(t, len(corners), 6) {return}
	for v, i in ([6]int{0, 1, 2, 0, 2, 3}) {
		testing.expect_value(t, corners[i], Index{v, 1-v%2, 0})
	}
	other := model.shapes[1].mesh.indices
	testing.expect_value(t, other[0], Index{0, -1, 0})
	testing.expect_value(t, other[1], Index{1, 0, -1})
	testing.expect_value(t, other[2], Index{2, -1, -1})
}

@(test)
invalid_input :: proc(t: ^testing.T) {
	for bad in ([]string{"f 1 1", "f 1 1 0", "f 1 1 -2", "f 1 1 2", "f 1 1 1/1",
	                    "f 1 1 1//1", "f 1 1 1/", "v x y z", "vn 1", "vt"}) {
		input := fmt.aprintf("o Shape\nv 0 0 0\nf 1 1 1\n%s", bad)
		defer delete(input)
		model, err := parse_obj(input)
		defer destroy(&model)
		detail, ok := err.(Parse_Error)
		testing.expect(t, ok)
		testing.expect_value(t, detail.line, 4)
		testing.expect_value(t, len(model.shapes), 0)
	}
}


@(test)
file_error :: proc(t: ^testing.T) {
	model, err := load_obj("")
	defer destroy(&model)
	io, ok := err.(os.Error)
	testing.expect(t, ok && io != nil)
}
