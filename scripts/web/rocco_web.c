// The browser calls of the web host that are simpler in C than in Odin: the
// Bridge's WebSocket, the page's location, the quit event, the asset fetch,
// the clipboard, the Store and the WebGPU read-back of the screenshot target.
#include <emscripten/em_js.h>
#include <emscripten/websocket.h>
#include <emscripten/wget.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <webgpu/webgpu.h>

EM_JS_DEPS(rocco_web, "$stringToUTF8,$UTF8ToString");

enum { ROCCO_SOCKET_OPEN, ROCCO_SOCKET_MESSAGE, ROCCO_SOCKET_CLOSED };

// socket names the connection, so the host can ignore one it has closed.
typedef void (*rocco_socket_event)(void *user, int socket, int kind, const uint8_t *data, uint32_t size);

typedef void (*rocco_read_done)(void *user, const uint8_t *rgba, int width, int height, const char *error);

// engine/platform_web.odin defines it. ok is 0 when the fetch failed.
void rocco_web_fetch_done(const char *file, int ok);

typedef void (*rocco_gpu_done)(void *user);

typedef struct rocco_socket {
	void *user;
	rocco_socket_event on_event;
} rocco_socket;

typedef struct rocco_read {
	WGPUBuffer buffer;
	int width, height;
	uint32_t row;
	rocco_read_done done;
	void *user;
} rocco_read;

// Writes the page's host name and its ?bridge value, each cut to its size.
EM_JS(void, rocco_web_location, (char *host, int host_size, char *bridge, int bridge_size), {
	stringToUTF8(location.hostname, host, host_size);
	stringToUTF8(new URLSearchParams(location.search).get("bridge") || "", bridge, bridge_size);
});

// Writes the Args from the page's URL query, each ended by a newline. An Arg
// is the decoded text between two "&", so "?a=1&b=" gives "a=1\nb=\n", as a
// command line would. The bridge word is the host's, and a word with a newline
// would split, so neither reaches the game. A word that does not fit stops the
// list, so no word arrives cut.
EM_JS(void, rocco_web_args, (char *out, int size), {
	var words = "";
	var encoder = new TextEncoder();
	var parts = location.search.slice(1).split("&");
	for (var i = 0; i < parts.length; i++) {
		var word = parts[i].split("+").join(" ");
		try { word = decodeURIComponent(word); } catch (e) {}
		if (word === "" || word.indexOf("\n") >= 0 || word.split("=")[0] === "bridge") { continue; }
		if (encoder.encode(words + word + "\n").length >= size) {
			console.warn("rocco: the URL query is too long, so the game gets only the words before " + JSON.stringify(word));
			break;
		}
		words += word + "\n";
	}
	stringToUTF8(words, out, size);
});

// The page decides what the player sees after the run ends.
EM_JS(void, rocco_web_dispatch_quit, (void), {
	window.dispatchEvent(new Event("rocco:quit"));
});

EM_JS(void, rocco_web_dispatch_ready, (void), {
	window.dispatchEvent(new Event("rocco:ready"));
});

// Returns 1 when the browser took the text. execCommand works from a frame
// callback for a short time after a key press or a click, also on a page that
// is not secure and in an iframe. navigator.clipboard works in neither, and
// answers only later.
EM_JS(int, rocco_web_copy, (const char *text), {
	var area = document.createElement("textarea");
	area.value = UTF8ToString(text);
	area.setAttribute("readonly", "");
	area.style.position = "fixed";
	area.style.left = "-100px";
	var focused = document.activeElement;
	document.body.appendChild(area);
	area.select();
	var took = false;
	try { took = document.execCommand("copy"); } catch (e) {}
	area.remove();
	if (focused) { focused.focus({ preventScroll: true }); }
	return took ? 1 : 0;
});

// The person's Person_System: 0 is MacOS, 1 is Other, 2 is Windows. An #assert
// in engine/vocabulary.odin fails the build if the enum changes.
// An iPad has a Mac's keys, and a browser can name an iPad a Mac.
EM_JS(uint8_t, rocco_web_system, (void), {
	var data = navigator.userAgentData;
	var name = (data && data.platform) || navigator.platform || "";
	return /^(mac|ip)/i.test(name) ? 0 : /^win/i.test(name) ? 2 : 1;
});

EM_JS(double, rocco_web_unix_seconds, (void), {
	return Math.floor(Date.now() / 1000);
});

// getTimezoneOffset gives the minutes from local time to UTC.
EM_JS(int, rocco_web_utc_offset, (void), {
	return -new Date().getTimezoneOffset();
});

// Finds each localStorage item whose name starts with the prefix, and returns
// the bytes that rocco_web_store_take writes: the rest of the name and then the
// value of each item, each as its size in 4 bytes, low byte first, and its
// UTF-8. It is empty when the browser gives the page no storage.
EM_JS(int, rocco_web_store_list, (const uint8_t *prefix, int prefix_size), {
	var start = new TextDecoder().decode(HEAPU8.slice(prefix, prefix + prefix_size));
	var encoder = new TextEncoder();
	var parts = [];
	var size = 0;
	function add(text) {
		var bytes = encoder.encode(text);
		parts.push(new Uint8Array(new Uint32Array([bytes.length]).buffer), bytes);
		size += 4 + bytes.length;
	}
	try {
		for (var i = 0; i < localStorage.length; i++) {
			var name = localStorage.key(i);
			if (name.indexOf(start) === 0) {
				add(name.slice(start.length));
				add(localStorage.getItem(name));
			}
		}
	} catch (e) {
		console.warn("rocco: the page has no localStorage, so the game gets no saved values: " + e.message);
	}
	Module.rocco_store = parts;
	return size;
});

EM_JS(void, rocco_web_store_take, (uint8_t *out), {
	Module.rocco_store.forEach(function (part) {
		HEAPU8.set(part, out);
		out += part.length;
	});
	Module.rocco_store = null;
});

// Returns 1 when the browser took the item. It refuses one past its quota, or
// any on a page with no storage. ignoreBOM keeps a U+FEFF at the start.
EM_JS(int, rocco_web_store_save, (const uint8_t *name, int name_size, const uint8_t *value, int value_size), {
	var decoder = new TextDecoder("utf-8", { ignoreBOM: true });
	try {
		localStorage.setItem(decoder.decode(HEAPU8.slice(name, name + name_size)), decoder.decode(HEAPU8.slice(value, value + value_size)));
		return 1;
	} catch (e) {
		console.warn("rocco: localStorage refused a value: " + e.message);
		return 0;
	}
});

EM_JS(int, rocco_web_store_remove, (const uint8_t *name, int name_size), {
	try {
		localStorage.removeItem(new TextDecoder("utf-8", { ignoreBOM: true }).decode(HEAPU8.slice(name, name + name_size)));
		return 1;
	} catch (e) {
		console.warn("rocco: localStorage refused a change: " + e.message);
		return 0;
	}
});

// Runs before sokol's paste listener. A paste of more than limit bytes of
// UTF-8 stops here.
EM_JS(void, rocco_web_paste_guard_open, (int limit), {
	Module.rocco_paste_guard = function (event) {
		var text = event.clipboardData ? event.clipboardData.getData("text") : "";
		if (text.length > limit || new TextEncoder().encode(text).length > limit) {
			event.stopImmediatePropagation();
			_rocco_web_paste_too_large();
		}
	};
	window.addEventListener("paste", Module.rocco_paste_guard, true);
});

EM_JS(void, rocco_web_paste_guard_close, (void), {
	window.removeEventListener("paste", Module.rocco_paste_guard, true);
});

// How many Web Workers the page can run beside its main thread. rocco.js sets
// rocco_worker when it has the compiled module that each worker needs.
EM_JS(int, rocco_web_workers, (void), {
	return Module.rocco_worker ? Math.max((navigator.hardwareConcurrency || 2) - 1, 1) : 0;
});

// A worker that still saves a texture in the browser's storage ends after that.
// The page takes no more results from it.
EM_JS(void, rocco_web_workers_stop, (void), {
	clearTimeout(Module.rocco_workers_idle);
	(Module.rocco_workers || []).forEach(function (worker) {
		if (!worker) { return; }
		if (worker.jobs === 0) {
			worker.terminate();
			return;
		}
		worker.onerror = function () { worker.terminate(); };
		worker.onmessage = function (event) {
			worker.jobs -= event.data.saved ? 1 : 0;
			if (worker.jobs === 0) { worker.terminate(); }
		};
	});
	Module.rocco_workers = [];
});

// A worker starts with its first job. All of them stop 1 second after the last
// texture is saved, because the memory of a wasm instance never gets smaller.
EM_JS(void, rocco_web_worker_send, (int index, const uint8_t *choices, int choices_size, const uint8_t *png, int png_size, const uint8_t *copy_name, int copy_name_size, int copy_size), {
	var workers = Module.rocco_workers = Module.rocco_workers || [];
	clearTimeout(Module.rocco_workers_idle);
	if (!workers[index]) {
		var worker = null;
		var failed = function (event) {
			if (workers !== Module.rocco_workers) { return; }
			console.warn("rocco: the page cannot run Web Workers, so it loads textures on its main thread: " + (event.message || "the browser refused them"));
			Module.rocco_worker = null;
			_rocco_web_workers_failed();
		};
		try {
			worker = Module.rocco_worker();
		} catch (error) {
			// The host is still in the call that sends the job.
			setTimeout(failed, 0, error);
			return;
		}
		worker.onerror = failed;
		worker.onmessage = function (event) {
			var result = event.data;
			if (result.warning) {
				if (!Module.rocco_copies_warned) { console.warn(result.warning); }
				Module.rocco_copies_warned = true;
				return;
			}
			if (result.saved) {
				worker.jobs -= 1;
				if (workers.every(function (each) { return !each || each.jobs === 0; })) {
					Module.rocco_workers_idle = setTimeout(rocco_web_workers_stop, 1000);
				}
				return;
			}
			if (result.width > 0) {
				var pixels = _rocco_web_worker_memory(index, result.pixels.length);
				HEAPU8.set(result.pixels, pixels);
				// This frees the buffer now. The browser can collect hundreds of MB late.
				if (result.pixels.buffer.transfer) { result.pixels.buffer.transfer(0); }
			}
			_rocco_web_worker_done(index, result.width, result.height, result.format, result.copied ? 1 : 0, result.milliseconds);
		};
		worker.jobs = 0;
		workers[index] = worker;
	}
	workers[index].jobs += 1;
	var bytes = HEAPU8.slice(png, png + png_size);
	workers[index].postMessage({
		choices: HEAPU8.slice(choices, choices + choices_size),
		png: bytes,
		copy: new TextDecoder().decode(HEAPU8.slice(copy_name, copy_name + copy_name_size)),
		copy_size: copy_size,
	}, [bytes.buffer]);
});

static void rocco_fetch_loaded(const char *file) {
	rocco_web_fetch_done(file, 1);
}

static void rocco_fetch_failed(const char *file) {
	rocco_web_fetch_done(file, 0);
}

// Fetches the page's file at path, relative to the page, into the same path
// of the file system. rocco_web_fetch_done gets the absolute path between
// Frames.
void rocco_web_fetch(const char *path) {
	static const char hex[] = "0123456789ABCDEF";
	size_t size = strlen(path);
	char *url = malloc(size * 3 + 1);
	char *at = url;
	for (size_t i = 0; i < size; i++) {
		unsigned char c = (unsigned char)path[i];
		if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || strchr("-._~/", c)) {
			*at++ = (char)c;
		} else {
			*at++ = '%';
			*at++ = hex[c >> 4];
			*at++ = hex[c & 15];
		}
	}
	*at = 0;
	emscripten_async_wget(url, path, rocco_fetch_loaded, rocco_fetch_failed);
	free(url);
}

static bool rocco_socket_on_open(int type, const EmscriptenWebSocketOpenEvent *e, void *data) {
	rocco_socket *s = data;
	s->on_event(s->user, e->socket, ROCCO_SOCKET_OPEN, NULL, 0);
	return true;
}

static bool rocco_socket_on_message(int type, const EmscriptenWebSocketMessageEvent *e, void *data) {
	rocco_socket *s = data;
	// A text message holds a terminating zero that is not part of the text.
	uint32_t size = e->isText && e->numBytes > 0 ? e->numBytes - 1 : e->numBytes;
	s->on_event(s->user, e->socket, ROCCO_SOCKET_MESSAGE, e->data, size);
	return true;
}

static bool rocco_socket_on_close(int type, const EmscriptenWebSocketCloseEvent *e, void *data) {
	rocco_socket *s = data;
	// A closed event's size is the close code.
	s->on_event(s->user, e->socket, ROCCO_SOCKET_CLOSED, NULL, e->code);
	emscripten_websocket_delete(e->socket);
	free(s);
	return true;
}

bool rocco_web_socket_supported(void) {
	return emscripten_websocket_is_supported();
}

// Returns the socket, or 0. on_event gets CLOSED once, after which the
// socket is gone. A failed connection only closes.
int rocco_web_socket_open(int port, void *user, rocco_socket_event on_event) {
	char url[64];
	snprintf(url, sizeof url, "ws://127.0.0.1:%d/", port);
	EmscriptenWebSocketCreateAttributes attributes;
	emscripten_websocket_init_create_attributes(&attributes);
	attributes.url = url;
	attributes.createOnMainThread = true;
	EMSCRIPTEN_WEBSOCKET_T socket = emscripten_websocket_new(&attributes);
	if (socket <= 0) {
		return 0;
	}
	rocco_socket *s = malloc(sizeof *s);
	s->user = user;
	s->on_event = on_event;
	emscripten_websocket_set_onopen_callback(socket, s, rocco_socket_on_open);
	emscripten_websocket_set_onmessage_callback(socket, s, rocco_socket_on_message);
	// An error is always followed by a close.
	emscripten_websocket_set_onclose_callback(socket, s, rocco_socket_on_close);
	return socket;
}

bool rocco_web_socket_send(int socket, const char *text) {
	return emscripten_websocket_send_utf8_text(socket, text) == EMSCRIPTEN_RESULT_SUCCESS;
}

bool rocco_web_socket_unsent(int socket) {
	size_t size = 0;
	emscripten_websocket_get_buffered_amount(socket, &size);
	return size > 0;
}

// The browser sends what is queued before the close, and on_event still
// gets CLOSED.
void rocco_web_socket_close(int socket) {
	emscripten_websocket_close(socket, 1000, "the run ended");
}

static void rocco_work_done(WGPUQueueWorkDoneStatus status, WGPUStringView message, void *done, void *user) {
	((rocco_gpu_done)done)(user);
}

// Calls done once the GPU has finished all the work submitted so far.
void rocco_web_on_gpu_done(WGPUDevice device, rocco_gpu_done done, void *user) {
	WGPUQueue queue = wgpuDeviceGetQueue(device);
	WGPUQueueWorkDoneCallbackInfo callback = {
		.mode = WGPUCallbackMode_AllowSpontaneous,
		.callback = rocco_work_done,
		.userdata1 = (void *)done,
		.userdata2 = user,
	};
	wgpuQueueOnSubmittedWorkDone(queue, callback);
	wgpuQueueRelease(queue);
}

static void rocco_read_mapped(WGPUMapAsyncStatus status, WGPUStringView message, void *data, void *unused) {
	rocco_read *r = data;
	if (status != WGPUMapAsyncStatus_Success) {
		char error[256];
		snprintf(error, sizeof error, "the target did not map: %.*s", (int)(message.length == WGPU_STRLEN ? strlen(message.data) : message.length), message.data ? message.data : "");
		r->done(r->user, NULL, r->width, r->height, error);
	} else {
		size_t tight = (size_t)r->width * 4;
		const uint8_t *mapped = wgpuBufferGetConstMappedRange(r->buffer, 0, (size_t)r->row * r->height);
		uint8_t *rgba = malloc(tight * r->height);
		for (int y = 0; y < r->height; y++) {
			memcpy(rgba + tight * y, mapped + (size_t)r->row * y, tight);
		}
		wgpuBufferUnmap(r->buffer);
		r->done(r->user, rgba, r->width, r->height, NULL);
		free(rgba);
	}
	wgpuBufferRelease(r->buffer);
	free(r);
}

// Copies the texture into a buffer and calls done once the buffer maps,
// after the frames already queued. The copy needs rows of 256 bytes.
void rocco_web_read_texture(WGPUDevice device, WGPUTexture texture, int width, int height, rocco_read_done done, void *user) {
	rocco_read *r = calloc(1, sizeof *r);
	r->width = width;
	r->height = height;
	r->row = ((uint32_t)width * 4 + 255) & ~255u;
	r->done = done;
	r->user = user;
	WGPUBufferDescriptor buffer_desc = {
		.usage = WGPUBufferUsage_CopyDst | WGPUBufferUsage_MapRead,
		.size = (uint64_t)r->row * height,
	};
	r->buffer = wgpuDeviceCreateBuffer(device, &buffer_desc);
	WGPUCommandEncoder encoder = wgpuDeviceCreateCommandEncoder(device, NULL);
	WGPUTexelCopyTextureInfo source = {.texture = texture, .aspect = WGPUTextureAspect_All};
	WGPUTexelCopyBufferInfo destination = {.layout = {.bytesPerRow = r->row, .rowsPerImage = (uint32_t)height}, .buffer = r->buffer};
	WGPUExtent3D size = {(uint32_t)width, (uint32_t)height, 1};
	wgpuCommandEncoderCopyTextureToBuffer(encoder, &source, &destination, &size);
	WGPUCommandBuffer commands = wgpuCommandEncoderFinish(encoder, NULL);
	WGPUQueue queue = wgpuDeviceGetQueue(device);
	wgpuQueueSubmit(queue, 1, &commands);
	wgpuCommandBufferRelease(commands);
	wgpuCommandEncoderRelease(encoder);
	wgpuQueueRelease(queue);
	WGPUBufferMapCallbackInfo callback = {
		.mode = WGPUCallbackMode_AllowSpontaneous,
		.callback = rocco_read_mapped,
		.userdata1 = r,
	};
	wgpuBufferMapAsync(r->buffer, WGPUMapMode_Read, 0, (size_t)r->row * height, callback);
}
