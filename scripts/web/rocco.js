// A Page calls rocco_start() and listens on window for these events, each
// with { reason, message }:
//   rocco:unsupported  insecure, no-webgpu, no-adapter
//   rocco:stopped      load, canvas, abort, exit
// rocco.js writes each message to the console and shows nothing itself.
// The host also dispatches rocco:ready after its first frame and rocco:quit
// after the run ends, both with no detail.
// These names and reasons are a contract that game Pages depend on.
(function () {
	var started = false;

	function report(type, reason, message) {
		console.error(message);
		window.dispatchEvent(new CustomEvent(type, { detail: { reason: reason, message: message } }));
	}

	// index.data.js preloads index.data into the file system, and it must run
	// before index.js starts the engine.
	function load(sources) {
		if (sources.length === 0) {
			return;
		}
		var script = document.createElement("script");
		script.src = sources[0];
		script.onload = function () { load(sources.slice(1)); };
		script.onerror = function () {
			report("rocco:stopped", "load", "The page could not load " + sources[0] + ".");
		};
		document.body.appendChild(script);
	}

	// The code of a Web Worker of the host. It runs in the worker, so it uses
	// nothing from this file. Its first message is the compiled index.wasm. Each
	// later one is a PNG, which it answers with a texture.
	function texture_worker() {
		// The site's copies of the textures that the GPU takes as BC7. Games on one
		// site share them. The browser can delete them at any time.
		var LIMIT = 500e6;
		var warned = false;
		var wasm = null;
		var copies = new Promise(function (resolve) {
			var request = indexedDB.open("rocco-imports", 1);
			request.onupgradeneeded = function () {
				request.result.createObjectStore("copies");
				request.result.createObjectStore("uses");
			};
			request.onsuccess = function () { resolve(request.result); };
			request.onerror = function () { warn(request.error); resolve(null); };
			// A browser can leave the request open, and the game waits for the texture.
			setTimeout(function () { resolve(null); }, 2000);
		}).catch(function (error) { warn(error); return null; });

		function warn(error) {
			if (!warned) {
				postMessage({ warning: "rocco: the browser keeps no copies of the textures, so the next visit converts them again: " + (error && error.message) });
			}
			warned = true;
		}

		// The last use has its own store, so a read does not write the copy again.
		function used(db, name, size) {
			db.transaction("uses", "readwrite").objectStore("uses").put({ size: size, time: Date.now() }, name);
		}

		function read(db, name, size) {
			return new Promise(function (resolve) {
				if (!db || !name) {
					resolve(null);
					return;
				}
				var request = db.transaction("copies").objectStore("copies").get(name);
				request.onerror = function () { resolve(null); };
				request.onsuccess = function () {
					var copy = request.result;
					var good = copy && copy.pixels.length === size;
					if (good) {
						used(db, name, size);
					}
					resolve(good ? copy : null);
				};
			}).catch(function (error) { warn(error); return null; });
		}

		// Saves a copy, then deletes the ones with the oldest last use above LIMIT.
		// Calls done when the browser has it, or refused it.
		function save(db, name, copy, done) {
			var change = db.transaction(["copies", "uses"], "readwrite");
			var pixels = change.objectStore("copies");
			var uses = change.objectStore("uses");
			change.oncomplete = done;
			change.onabort = function () { warn(change.error); done(); };
			pixels.put(copy, name);
			uses.put({ size: copy.pixels.length, time: Date.now() }, name);
			var names = uses.getAllKeys();
			var all = uses.getAll();
			all.onsuccess = function () {
				var total = 0;
				var order = all.result.map(function (use, i) {
					total += use.size;
					return { name: names.result[i], size: use.size, time: use.time };
				}).sort(function (a, b) { return a.time - b.time; });
				for (var i = 0; i < order.length && total > LIMIT; i++) {
					pixels.delete(order[i].name);
					uses.delete(order[i].name);
					total -= order[i].size;
				}
			};
		}

		// The game's own module, so a worker makes the same texture as the host. It
		// needs only memory and a clock from the page.
		async function start(module) {
			var imports = {};
			WebAssembly.Module.imports(module).forEach(function (item) {
				imports[item.module] = imports[item.module] || {};
				imports[item.module][item.name] = function () { throw new Error("a worker called " + item.name); };
			});
			var clock = function () { return performance.now(); };
			imports.env.emscripten_get_now = clock;
			imports.env.emscripten_performance_now = clock;
			// emscripten's start code reads the environment, which is empty here.
			imports.wasi_snapshot_preview1.environ_sizes_get = function (count, size) {
				new Uint32Array(wasm.memory.buffer, count, 1)[0] = 0;
				new Uint32Array(wasm.memory.buffer, size, 1)[0] = 0;
				return 0;
			};
			imports.wasi_snapshot_preview1.environ_get = function () { return 0; };
			imports.env.emscripten_resize_heap = function (size) {
				var memory = wasm.memory;
				try {
					memory.grow(Math.ceil(((size >>> 0) - memory.buffer.byteLength) / 65536));
					return 1;
				} catch (error) {
					return 0;
				}
			};
			wasm = (await WebAssembly.instantiate(module, imports)).exports;
			wasm.emscripten_stack_init();
			wasm.__wasm_call_ctors();
			wasm.rocco_web_worker_start();
		}

		function put(bytes) {
			var at = wasm.malloc(bytes.length);
			new Uint8Array(wasm.memory.buffer).set(bytes, at);
			return at;
		}

		function build(job) {
			var choices = put(job.choices);
			var png = put(job.png);
			// The run can grow the memory, which replaces its buffer.
			var at = wasm.rocco_web_worker_run(choices, png, job.png.length);
			var result = new Int32Array(wasm.memory.buffer, at, 5);
			var texture = {
				pixels: new Uint8Array(wasm.memory.buffer).slice(result[0], result[0] + result[1]),
				width: result[2],
				height: result[3],
				format: result[4],
			};
			wasm.rocco_web_worker_free();
			wasm.free(png);
			wasm.free(choices);
			return texture;
		}

		async function run(job) {
			var began = performance.now();
			var db = job.copy ? await copies : null;
			var texture = await read(db, job.copy, job.copy_size);
			var copied = texture !== null;
			// The page can end this worker after the message, so it follows the save.
			var done = function () { postMessage({ saved: true }); };
			var saves = false;
			if (!copied) {
				texture = build(job);
				// put copies the pixels, so the message can take them after it.
				if (db && texture.width > 0) {
					try {
						save(db, job.copy, texture, done);
						saves = true;
					} catch (error) {
						warn(error);
					}
				}
			}
			texture.copied = copied;
			texture.milliseconds = performance.now() - began;
			postMessage(texture, [texture.pixels.buffer]);
			// This frees the PNG now, not when the browser collects it.
			if (job.png.buffer.transfer) {
				job.png.buffer.transfer(0);
			}
			if (!saves) {
				done();
			}
		}

		// A failure in a promise does not reach the page's onerror.
		function fail(error) {
			setTimeout(function () { throw error; });
		}

		var ready = null;
		onmessage = function (event) {
			if (!ready) {
				ready = start(event.data);
				ready.catch(fail);
				return;
			}
			ready.then(function () { return run(event.data); }).catch(fail);
		};
	}

	function instantiate(imports, done) {
		var url = window.Module.locateFile ? window.Module.locateFile("index.wasm", "") : "index.wasm";
		var made = fetch(url).then(function (response) {
			if (!response.ok) {
				throw new Error(response.status + " " + response.url);
			}
			// A server can send index.wasm with another type, which streaming refuses.
			if ((response.headers.get("Content-Type") || "").split(";")[0].trim() === "application/wasm") {
				return WebAssembly.instantiateStreaming(response, imports);
			}
			return response.arrayBuffer().then(function (bytes) { return WebAssembly.instantiate(bytes, imports); });
		});
		made.then(function (result) {
			window.Module.rocco_worker = function () {
				var url = URL.createObjectURL(new Blob(["(" + texture_worker + ")();"], { type: "text/javascript" }));
				try {
					var worker = new Worker(url);
					worker.postMessage(result.module);
					return worker;
				} finally {
					URL.revokeObjectURL(url);
				}
			};
			done(result.instance, result.module);
		}).catch(function (error) {
			console.error(error);
			report("rocco:stopped", "load", "The page could not load index.wasm.");
		});
	}

	// The engine draws with WebGPU only. Each way it can be missing has its
	// own fix, so the message names the one found and nothing loads.
	// Waiting for the parsed page means the canvas and body exist, and a Page
	// that calls rocco_start() before it adds its listeners still gets every event.
	async function start() {
		await new Promise(function (resolve) {
			if (document.readyState === "loading") {
				document.addEventListener("DOMContentLoaded", resolve);
			} else {
				resolve();
			}
		});
		if (!window.isSecureContext) {
			report("rocco:unsupported", "insecure", "This game needs WebGPU, which a browser gives only to a page served over https or from localhost. Open the page at an https:// or http://localhost address.");
			return;
		}
		if (!navigator.gpu) {
			report("rocco:unsupported", "no-webgpu", "This game needs WebGPU, and this browser does not have it. Try a recent Chrome or Edge on a desktop.");
			return;
		}
		var adapter = null;
		try {
			adapter = await navigator.gpu.requestAdapter();
		} catch (error) {
			console.error(error);
		}
		if (!adapter) {
			report("rocco:unsupported", "no-adapter", "This game needs WebGPU, and the browser found no GPU for it. Check that graphics acceleration is on in the browser settings. chrome://gpu shows the WebGPU status.");
			return;
		}
		// sokol_app finds the canvas by its default selector, #canvas.
		var canvas = document.getElementById("canvas");
		if (!canvas) {
			report("rocco:stopped", "canvas", "The page has no <canvas id=\"canvas\">, so the game has nowhere to draw.");
			return;
		}
		// rocco.js owns Module, so a Module that the Page defines is replaced.
		window.Module = {
			canvas: canvas,
			instantiateWasm: instantiate,
			print: function (text) { console.log(text); },
			printErr: function (text) { console.error(text); },
			// A debug build's asserts abort with no message, so the stack names the call.
			onAbort: function (what) {
				console.error(new Error("abort").stack);
				report("rocco:stopped", "abort", "The game stopped: " + what);
			},
			// A zero exit code follows a Quit, which the host reports as rocco:quit.
			onExit: function (code) {
				if (code !== 0) {
					report("rocco:stopped", "exit", "The game stopped with exit code " + code + ". The browser console shows why.");
				}
			},
		};
		load(["index.data.js", "index.js"]);
	}

	window.rocco_start = function () {
		if (started) {
			return;
		}
		started = true;
		start();
	};

	// miniaudio resumes its AudioContext on a click or touch. A key press also counts.
	window.addEventListener("keydown", function () {
		if (window.miniaudio && window.miniaudio.unlock) {
			window.miniaudio.unlock();
		}
	}, true);

	// sokol cancels mousedown on the canvas, and a cancelled mousedown moves no
	// focus. In an iframe, a click would then leave the keys with the parent page.
	window.addEventListener("pointerdown", function () {
		window.focus();
	}, true);

	// A Driver must reach the game past any start screen the Page shows. The
	// host check and the empty-value rule match the engine's Bridge, so a
	// public page never starts on its own.
	var local = location.hostname === "localhost" || location.hostname === "127.0.0.1";
	if (local && new URLSearchParams(location.search).get("bridge")) {
		window.rocco_start();
	}
})();
