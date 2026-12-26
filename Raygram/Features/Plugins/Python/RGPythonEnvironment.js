// Executed only in Python contexts, after the regular RayGram bridge. Brython
// provides its own empty document. A file URL selects offline imports (VFS only).
globalThis.self = globalThis;
globalThis.window = globalThis;
globalThis.location = new URL("file://raygram.invalid/main.py");
globalThis.performance = { now: Date.now };
globalThis.addEventListener = () => {};
globalThis.Event = globalThis.CustomEvent = class {};
if (typeof globalThis.queueMicrotask !== "function") {
    // Bare JavaScriptCore has Promise but no DOM microtask helper.
    globalThis.queueMicrotask = function (callback) { Promise.resolve().then(callback); };
}
if (!Object.hasOwn) {
    Object.hasOwn = (object, key) => Object.prototype.hasOwnProperty.call(object, key);
}
if (!Set.prototype.difference) {
    Set.prototype.difference = function (other) {
        return new Set(Array.from(this).filter(key => !other.has(key)));
    };
}
