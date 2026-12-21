package main

import "./obj"
import "base:runtime"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "vendor:sdl3"
import "vendor:wgpu"
import "vendor:wgpu/sdl3glue"

Vec3 :: [3]f32
Vec4 :: [4]f32

VertexAttributes :: struct {
	position: Vec3,
	normal:   Vec3,
	color:    Vec3,
}

Uniforms :: struct #align (16) {
	projectionMatrix: matrix[4, 4]f32,
	viewMatrix:       matrix[4, 4]f32,
	modelMatrx:       matrix[4, 4]f32,
	color:            Vec4,
	time:             f32,
}

#assert(align_of(Uniforms) == 16)

// Scale the object
S := matrix[4, 4]f32{
	0.3, 0.0, 0.0, 0.0,
	0.0, 0.3, 0.0, 0.0,
	0.0, 0.0, 0.3, 0.0,
	0.0, 0.0, 0.0, 1.0,
}

// Translate the object
T1 := matrix[4, 4]f32{
	1.0, 0.0, 0.0, 0.5,
	0.0, 1.0, 0.0, 0.0,
	0.0, 0.0, 1.0, 0.0,
	0.0, 0.0, 0.0, 1.0,
}

vertex_stride: u64 = 6
depth_texture_format: wgpu.TextureFormat = .Depth24Plus

state: struct {
	ctx:                runtime.Context,
	window:             ^sdl3.Window,
	instance:           wgpu.Instance,
	surface:            wgpu.Surface,
	adapter:            wgpu.Adapter,
	device:             wgpu.Device,
	config:             wgpu.SurfaceConfiguration,
	queue:              wgpu.Queue,
	pipeline_layout:    wgpu.PipelineLayout,
	pipeline:           wgpu.RenderPipeline,
	surface_format:     wgpu.TextureFormat,
	alpha_mode:         wgpu.CompositeAlphaMode,
	vertex_buffer:      wgpu.Buffer,
	index_count:        u32,
	uniform_buffer:     wgpu.Buffer,
	uniforms_data:      Uniforms,
	bind_group_layout:  wgpu.BindGroupLayout,
	bind_group:         wgpu.BindGroup,
	depth_texture:      wgpu.Texture,
	depth_texture_view: wgpu.TextureView,
}


main :: proc() {
	state.ctx = context

	_ = sdl3.Init(sdl3.INIT_VIDEO)
	defer sdl3.Quit()

	state.window = sdl3.CreateWindow(
		"Space Garbo",
		640,
		480,
		sdl3.WINDOW_HIGH_PIXEL_DENSITY | sdl3.WINDOW_RESIZABLE,
	)
	defer sdl3.DestroyWindow(state.window)

	state.instance = wgpu.CreateInstance()
	state.surface = sdl3glue.GetSurface(state.instance, state.window)

	wgpu.InstanceRequestAdapter(
		state.instance,
		&{compatibleSurface = state.surface},
		{callback = on_adapter},
	)
	wgpu.AdapterRequestDevice(state.adapter, nil, {callback = on_device})

	check_supported_limits()
	configure_surface()
	vertex_data, err := load_geometry_from_obj("./resources/mammoth.obj")
	if err != nil {
		fmt.printf("failed to load geometry data : %s \n", err)
		return
	}
	create_buffers(vertex_data)
	create_depth_texture()
	create_depth_texture_view()
	configure_pipeline()

	run()

	finish()
}


on_adapter :: proc "c" (
	status: wgpu.RequestAdapterStatus,
	adapter: wgpu.Adapter,
	message: string,
	_, _: rawptr,
) {
	context = state.ctx
	if status != .Success || adapter == nil {
		fmt.panicf("request adapter failure: [%v] %s", status, message)
	}

	state.adapter = adapter
}

on_device :: proc "c" (
	status: wgpu.RequestDeviceStatus,
	device: wgpu.Device,
	message: string,
	_, _: rawptr,
) {
	context = state.ctx
	if status != .Success || device == nil {
		fmt.panicf("request device failure: [%v] %s", status, message)
	}
	state.device = device
}

check_supported_limits :: proc() {
	supportedLimits, status := wgpu.AdapterGetLimits(state.adapter)
	if status == .Error {
		fmt.println("failed to get adapter limits")
	}

	fmt.printf("adapter.maxVertexAdapters : %d \n", supportedLimits.maxVertexAttributes)

	supportedLimits, status = wgpu.DeviceGetLimits(state.device)
	if status == .Error {
		fmt.println("failed to get device limits")
	}
	fmt.printf("device.maxVertexAdapters : %d \n", supportedLimits.maxVertexAttributes)
}

configure_surface :: proc() {
	width, height := get_frame_buffer_size()

	surface_capabilities, status := wgpu.SurfaceGetCapabilities(state.surface, state.adapter)
	if status == .Error {
		panic("surface capabilites are impossible to get")
	}
	defer wgpu.SurfaceCapabilitiesFreeMembers(surface_capabilities)

	if surface_capabilities.formatCount == 0 || surface_capabilities.alphaModeCount == 0 {
		panic("no formats available")
	}

	state.surface_format = surface_capabilities.formats[0]
	state.alpha_mode = surface_capabilities.alphaModes[0]


	fmt.println("surface_format : ", state.surface_format)

	state.config = wgpu.SurfaceConfiguration {
		device      = state.device,
		usage       = {.RenderAttachment},
		format      = state.surface_format,
		width       = width,
		height      = height,
		presentMode = .Fifo,
		alphaMode   = state.alpha_mode,
	}

	wgpu.SurfaceConfigure(state.surface, &state.config)
	state.queue = wgpu.DeviceGetQueue(state.device)
}

Error :: union {
	os.Error,
	obj.Error,
	string,
}

configure_pipeline :: proc() -> Error {
	color_target := wgpu.ColorTargetState {
		format    = state.surface_format,
		blend     = &{},
		writeMask = wgpu.ColorWriteMaskFlags_All,
	}


	shader_module := load_shader_module(state.device, "shader.wgsl") or_return

	state.bind_group_layout = wgpu.DeviceCreateBindGroupLayout(
		state.device,
		&{
			entryCount = 1,
			entries = raw_data(
				[]wgpu.BindGroupLayoutEntry {
					{
						binding = 0,
						visibility = {.Vertex, .Fragment},
						buffer = {type = .Uniform, minBindingSize = size_of(Uniforms)},
					},
				},
			),
		},
	)

	state.bind_group = wgpu.DeviceCreateBindGroup(
		state.device,
		&{
			layout = state.bind_group_layout,
			entryCount = 1,
			entries = raw_data(
				[]wgpu.BindGroupEntry {
					{
						binding = 0,
						buffer = state.uniform_buffer,
						offset = 0,
						size = size_of(Uniforms),
					},
				},
			),
		},
	)

	state.pipeline_layout = wgpu.DeviceCreatePipelineLayout(
		state.device,
		&{
			bindGroupLayoutCount = 1,
			bindGroupLayouts = raw_data([]wgpu.BindGroupLayout{state.bind_group_layout}),
		},
	)

	state.pipeline = wgpu.DeviceCreateRenderPipeline(
		state.device,
		&{
			layout = state.pipeline_layout,
			vertex = {
				bufferCount = 1,
				buffers = raw_data(
					[]wgpu.VertexBufferLayout {
						{
							attributeCount = 3,
							attributes = raw_data(
								[]wgpu.VertexAttribute {
									{shaderLocation = 0, format = .Float32x3, offset = 0},
									{
										shaderLocation = 1,
										format = .Float32x3,
										offset = auto_cast offset_of(VertexAttributes, normal),
									},
									{
										shaderLocation = 2,
										format = .Float32x3,
										offset = auto_cast offset_of(VertexAttributes, color),
									},
								},
							),
							arrayStride = size_of(VertexAttributes),
							stepMode = .Vertex,
						},
					},
				),
				entryPoint = "vs_main",
				constantCount = 0,
				module = shader_module,
			},
			primitive = {
				topology = .TriangleList,
				stripIndexFormat = .Undefined,
				frontFace = .CCW,
				cullMode = .None,
			},
			fragment = &{
				targetCount = 1,
				targets = &color_target,
				module = shader_module,
				entryPoint = "fs_main",
				constantCount = 0,
			},
			multisample = {count = 1, mask = max(u32), alphaToCoverageEnabled = false},
			depthStencil = &{
				depthCompare = .Less,
				depthWriteEnabled = .True,
				format = depth_texture_format,
				stencilReadMask = 0,
				stencilWriteMask = 0,
			},
		},
	)

	return nil
}

run :: proc() {
	event: sdl3.Event
	last := sdl3.GetTicksNS()

	main_loop: for {
		now := sdl3.GetTicksNS()
		delta := f64(now - last) / 1_000_000_000
		state.uniforms_data.time = f32(now) / 1_000_000_000
		last = now

		flags := sdl3.GetWindowFlags(state.window)
		if .MINIMIZED in flags {
			_ = sdl3.WaitEvent(nil)
		}

		for sdl3.PollEvent(&event) {
			#partial switch event.type {
			case .KEY_DOWN:
				if event.key.scancode == .ESCAPE {
					break main_loop
				}
			case .QUIT:
				break main_loop
			case .WINDOW_PIXEL_SIZE_CHANGED:
				resize_window()
			}
		}

		flags = sdl3.GetWindowFlags(state.window)
		if .MINIMIZED in flags {
			continue main_loop
		}

		surface_texture := wgpu.SurfaceGetCurrentTexture(state.surface)
		defer if surface_texture.texture != nil {
			wgpu.TextureRelease(surface_texture.texture)
		}
		switch surface_texture.status {
		case .SuccessOptimal, .SuccessSuboptimal:
		case .Timeout, .Outdated, .Lost:
			resize_window()
			continue main_loop
		case .Occluded:
			continue main_loop
		case .Error:
			panic("we have error")
		}

		target_view := wgpu.TextureCreateView(
			surface_texture.texture,
			&{
				label = "surface texture view",
				format = wgpu.TextureGetFormat(surface_texture.texture),
				dimension = ._2D,
				baseMipLevel = 0,
				mipLevelCount = 1,
				baseArrayLayer = 0,
				arrayLayerCount = 1,
				aspect = .All,
			},
		)
		defer wgpu.TextureViewRelease(target_view)

		color_attachent := wgpu.RenderPassColorAttachment {
			view       = target_view,
			loadOp     = .Clear,
			storeOp    = .Store,
			depthSlice = wgpu.DEPTH_SLICE_UNDEFINED,
			clearValue = [4]f64{0.05, 0.05, 0.05, 1.0},
		}

		depth_stencil_attachment := wgpu.RenderPassDepthStencilAttachment {
			view              = state.depth_texture_view,
			depthClearValue   = 1.0,
			depthLoadOp       = .Clear,
			depthStoreOp      = .Store,
			depthReadOnly     = false,
			stencilClearValue = 0,
			stencilLoadOp     = .Clear,
			stencilStoreOp    = .Store,
			stencilReadOnly   = true,
		}

		encoder := wgpu.DeviceCreateCommandEncoder(state.device, nil)
		defer wgpu.CommandEncoderRelease(encoder)

		render_pass := wgpu.CommandEncoderBeginRenderPass(
			encoder,
			&{
				colorAttachments = &color_attachent,
				colorAttachmentCount = 1,
				depthStencilAttachment = &depth_stencil_attachment,
			},
		)
		defer wgpu.RenderPassEncoderRelease(render_pass)
		wgpu.RenderPassEncoderSetPipeline(render_pass, state.pipeline)
		wgpu.RenderPassEncoderSetVertexBuffer(
			render_pass,
			0,
			state.vertex_buffer,
			0,
			wgpu.BufferGetSize(state.vertex_buffer),
		)

		angle1 := state.uniforms_data.time
		R1 := linalg.matrix4_rotate(angle1, [3]f32{0.0, 0.0, 1.0})
		state.uniforms_data.modelMatrx = R1 * T1 * S

		wgpu.QueueWriteBuffer(
			state.queue,
			state.uniform_buffer,
			0,
			&state.uniforms_data,
			size_of(Uniforms),
		)

		wgpu.RenderPassEncoderSetBindGroup(render_pass, 0, state.bind_group)
		wgpu.RenderPassEncoderDraw(render_pass, state.index_count, 1, 0, 0)
		wgpu.RenderPassEncoderEnd(render_pass)

		buffer := wgpu.CommandEncoderFinish(encoder, nil)
		defer wgpu.CommandBufferRelease(buffer)

		wgpu.QueueSubmit(state.queue, {buffer})
		wgpu.SurfacePresent(state.surface)
	}
}

create_buffers :: proc(vertex_data: []VertexAttributes) {
	state.index_count = auto_cast len(vertex_data)

	vertex_buf_desc := wgpu.BufferDescriptor {
		size  = u64(slice.size(vertex_data)),
		usage = {.CopyDst, .Vertex},
	}
	unifor_buf_desc := wgpu.BufferDescriptor {
		size  = size_of(Uniforms),
		usage = {.CopyDst, .Uniform},
	}

	state.vertex_buffer = wgpu.DeviceCreateBuffer(state.device, &vertex_buf_desc)
	state.uniform_buffer = wgpu.DeviceCreateBuffer(state.device, &unifor_buf_desc)

	wgpu.QueueWriteBuffer(
		state.queue,
		state.vertex_buffer,
		0,
		raw_data(vertex_data),
		uint(vertex_buf_desc.size),
	)

	state.uniforms_data = initial_uniforms()
	wgpu.QueueWriteBuffer(
		state.queue,
		state.uniform_buffer,
		0,
		&state.uniforms_data,
		size_of(Uniforms),
	)
}

finish :: proc() {

	wgpu.TextureViewRelease(state.depth_texture_view)
	wgpu.TextureDestroy(state.depth_texture)
	wgpu.TextureRelease(state.depth_texture)

	wgpu.BindGroupLayoutRelease(state.bind_group_layout)
	wgpu.BindGroupRelease(state.bind_group)
	wgpu.BufferRelease(state.uniform_buffer)
	wgpu.BufferRelease(state.vertex_buffer)
	wgpu.RenderPipelineRelease(state.pipeline)
	wgpu.PipelineLayoutRelease(state.pipeline_layout)
	wgpu.QueueRelease(state.queue)
	wgpu.DeviceRelease(state.device)
	wgpu.AdapterRelease(state.adapter)
	wgpu.SurfaceRelease(state.surface)
	wgpu.InstanceRelease(state.instance)
}

resize_window :: proc() {
	width, height := get_frame_buffer_size()
	if width == 0 || height == 0 {
		return
	}

	state.config.width = width
	state.config.height = height
	wgpu.SurfaceConfigure(state.surface, &state.config)
}

get_frame_buffer_size :: proc() -> (width, height: u32) {
	w, h: i32
	_ = sdl3.GetWindowSizeInPixels(state.window, &w, &h)
	return u32(w), u32(h)
}

Gemometry_Error :: union {
	os.Error,
	string,
}

load_geometry :: proc(
	path: string,
) -> (
	point_data: []f32,
	index_data: []u16,
	err: Gemometry_Error,
) {
	file_data := os.read_entire_file_from_path(path, context.allocator) or_return
	defer delete(file_data, context.allocator)

	Section :: enum {
		None,
		Points,
		Indices,
	}

	current_section := Section.None

	points: [dynamic]f32
	indicies: [dynamic]u16


	line_number: u16

	it := string(file_data)
	for line in strings.split_lines_iterator(&it) {
		line_number += 1

		if line == "[points]" {
			current_section = .Points
			continue
		}
		if line == "[indices]" {
			current_section = .Indices
			continue
		}

		if len(line) == 0 || line[0] == '#' {
			continue
		}

		switch current_section {
		case .Points:
			line := line
			for token in strings.fields_iterator(&line) {
				point, ok := strconv.parse_f32(token)
				if !ok {
					return nil, nil, fmt.aprintf(
						"invalid point value %q in %s at line %d",
						token,
						path,
						line_number,
					)
				}
				append(&points, point)
			}
		case .Indices:
			line := line
			for token in strings.fields_iterator(&line) {
				point, ok := strconv.parse_u64(token)
				if !ok {
					return nil, nil, fmt.aprintf(
						"invalid point value %q in %s at line %d",
						token,
						path,
						line_number,
					)
				}
				if point > u64(max(u16)) {
					return nil, nil, fmt.aprintf(
						"point values can't be higher than %d, got %d",
						max(u16),
						point,
					)
				}
				append(&indicies, auto_cast point)
			}
		case .None:
			continue
		}
	}

	return points[:], indicies[:], nil
}

load_geometry_from_obj :: proc(path: string) -> ([]VertexAttributes, Error) {
	model, err := obj.load_obj(path)
	if err != nil {
		return nil, err
	}
	defer obj.destroy(&model)

	first_shape := model.shapes[0]

	indicie_count := len(first_shape.mesh.indices)

	vertex_data := make([]VertexAttributes, indicie_count)

	for i in 0 ..< indicie_count {
		idx := first_shape.mesh.indices[i]

		pos := model.attrib.vertices[idx.vertex_index]
		normal := model.attrib.normals[idx.normal_index]

		vertex_data[i].position = {pos.x, -pos.z, pos.y}
		vertex_data[i].normal = {normal.x, -normal.z, normal.y}
		vertex_data[i].color = model.attrib.colors[idx.vertex_index]
	}


	return vertex_data, nil
}

load_shader_module :: proc(
	device: wgpu.Device,
	path: string,
) -> (
	shader_module: wgpu.ShaderModule,
	err: os.Error,
) {
	shader := os.read_entire_file_from_path(path, context.allocator) or_return

	return wgpu.DeviceCreateShaderModule(
			state.device,
			&{
				nextInChain = &wgpu.ShaderSourceWGSL {
					sType = .ShaderSourceWGSL,
					code = string(shader),
				},
			},
		),
		nil
}

create_depth_texture :: proc() {
	state.depth_texture = wgpu.DeviceCreateTexture(
		state.device,
		&{
			dimension = ._2D,
			format = depth_texture_format,
			mipLevelCount = 1,
			sampleCount = 1,
			size = {640, 480, 1},
			usage = {.RenderAttachment},
			viewFormatCount = 1,
			viewFormats = &depth_texture_format,
		},
	)
}

create_depth_texture_view :: proc() {
	state.depth_texture_view = wgpu.TextureCreateView(
		state.depth_texture,
		&{
			aspect = .DepthOnly,
			baseArrayLayer = 0,
			arrayLayerCount = 1,
			baseMipLevel = 0,
			mipLevelCount = 1,
			dimension = ._2D,
			format = depth_texture_format,
		},
	)
}

initial_uniforms :: proc() -> Uniforms {

	focalPoint := [3]f32{0.0, 0.0, -1.0}
	T2 := matrix[4, 4]f32{
		1.0, 0.0, 0.0, -focalPoint[0],
		0.0, 1.0, 0.0, -focalPoint[1],
		0.0, 0.0, 1.0, -focalPoint[2],
		0.0, 0.0, 0.0, 1.0,
	}

	angle1: f32 = 2.0
	c1 := math.cos(angle1)
	s1 := math.cos(angle1)
	R1 := matrix[4, 4]f32{
		c1, s1, 0.0, 0.0,
		-s1, c1, 0.0, 0.0,
		0.0, 0.0, 1.0, 0.0,
		0.0, 0.0, 0.0, 1.0,
	}

	angle2: f32 = 3.0 * math.PI / 4.0
	c2 := math.cos(angle2)
	s2 := math.sin(angle2)
	R2 := matrix[4, 4]f32{
		1.0, 0.0, 0.0, 0.0,
		0.0, c2, s2, 0.0,
		0.0, -s2, c2, 0.0,
		0.0, 0.0, 0.0, 1.0,
	}

	ratio: f32 = 640.0 / 480.0
	focalLength: f32 = 2.0
	near: f32 = 0.01
	far: f32 = 100
	divider: f32 = 1 / (focalLength * (far - near))

	projection_matrix := matrix[4, 4]f32{
		1.0, 0.0, 0.0, 0.0,
		0.0, ratio, 0.0, 0.0,
		0.0, 0.0, far * divider, -far * near * divider,
		0.0, 0.0, 1.0 / focalLength, 0.0,
	}

	return {
		modelMatrx = R1 * T1 * S,
		viewMatrix = T2 * R2,
		projectionMatrix = projection_matrix,
		time = 0,
		color = [4]f32{0.0, 1.0, 0.4, 1.0},
	}
}
