package main

import "base:runtime"
import "core:fmt"
import "vendor:sdl3"
import "vendor:wgpu"
import "vendor:wgpu/sdl3glue"


state: struct {
	ctx:             runtime.Context,
	window:          ^sdl3.Window,
	instance:        wgpu.Instance,
	surface:         wgpu.Surface,
	adapter:         wgpu.Adapter,
	device:          wgpu.Device,
	config:          wgpu.SurfaceConfiguration,
	queue:           wgpu.Queue,
	color:           wgpu.Color,
	pipeline_layout: wgpu.PipelineLayout,
	pipeline:        wgpu.RenderPipeline,
	surface_format:  wgpu.TextureFormat,
	alpha_mode:      wgpu.CompositeAlphaMode,
}


main :: proc() {
	state.ctx = context


	_ = sdl3.Init(sdl3.INIT_VIDEO)
	defer sdl3.Quit()

	state.window = sdl3.CreateWindow(
		"Space Garbo",
		600,
		400,
		sdl3.WINDOW_HIGH_PIXEL_DENSITY | sdl3.WINDOW_MAXIMIZED | sdl3.WINDOW_RESIZABLE,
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

	configure_surface()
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

configure_pipeline :: proc() {

	color_target := wgpu.ColorTargetState {
		format    = state.surface_format,
		blend     = &{},
		writeMask = wgpu.ColorWriteMaskFlags_All,
	}

	shader :: `
        @vertex
        fn vs_main(@builtin(vertex_index) in_vertex_index: u32) -> @builtin(position) vec4f {
            var p = vec2f(0.0, 0.0);
            if (in_vertex_index == 0u) {
                p = vec2f(-0.5, -0.5);
            } else if (in_vertex_index == 1u) {
                p = vec2f(0.5, -0.5);
            } else {
                p = vec2f(0.0, 0.5);
            }
            return vec4f(p, 0.0, 1.0);
        }

        @fragment
        fn fs_main() -> @location(0) vec4f {
            return vec4f(0.0, 0.4, 1.0, 1.0);
        }`


	shader_module := wgpu.DeviceCreateShaderModule(
		state.device,
		&{nextInChain = &wgpu.ShaderSourceWGSL{sType = .ShaderSourceWGSL, code = shader}},
	)
	state.pipeline_layout = wgpu.DeviceCreatePipelineLayout(state.device, &{})
	state.pipeline = wgpu.DeviceCreateRenderPipeline(
		state.device,
		&{
			layout = state.pipeline_layout,
			vertex = {
				bufferCount = 0,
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
		},
	)
}

run :: proc() {

	event: sdl3.Event

	state.color = wgpu.Color{0.9, 0.1, 0.2, 1.0}

	main_loop: for {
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
			case:
				fmt.println(event.type)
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
			fmt.println("we drawing")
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
			clearValue = state.color,
		}

		encoder := wgpu.DeviceCreateCommandEncoder(state.device, nil)
		defer wgpu.CommandEncoderRelease(encoder)

		render_pass := wgpu.CommandEncoderBeginRenderPass(
			encoder,
			&{colorAttachments = &color_attachent, colorAttachmentCount = 1},
		)
		defer wgpu.RenderPassEncoderRelease(render_pass)


		wgpu.RenderPassEncoderSetPipeline(render_pass, state.pipeline)
		wgpu.RenderPassEncoderDraw(render_pass, 3, 1, 0, 0)

		wgpu.RenderPassEncoderEnd(render_pass)

		buffer := wgpu.CommandEncoderFinish(encoder, nil)
		defer wgpu.CommandBufferRelease(buffer)

		wgpu.QueueSubmit(state.queue, {buffer})
		wgpu.SurfacePresent(state.surface)


		state.color = color_change(state.color)
	}
}

color_change :: proc(color: wgpu.Color) -> wgpu.Color {
	out: wgpu.Color

	if color[0] >= 1.0 {
		out[0] = 0.0
	} else {
		out[0] = color[0] + 0.1
	}
	if color[1] >= 1.0 {
		out[1] = 0.0
	} else {
		out[1] = color[1] + 0.1
	}
	if color[2] >= 1.0 {
		out[2] = 0.0
	} else {
		out[2] = color[2] + 0.1
	}

	out[3] = color[3]


	return out
}

finish :: proc() {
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
