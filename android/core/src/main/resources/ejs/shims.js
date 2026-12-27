globalThis.XMLHttpRequest = { prototype: {} };
globalThis.URL = class URL {
    constructor(url) {
        this.href = url;
        const match = url.match(/^(https?:)\/\/([^/:]+)(:(\d+))?(\/[^?#]*)?(\?[^#]*)?(#.*)?$/);
        this.protocol = match ? match[1] : '';
        this.hostname = match ? match[2] : '';
        this.port = match && match[4] ? match[4] : '';
        this.pathname = match && match[5] ? match[5] : '/';
        this.search = match && match[6] ? match[6] : '';
        this.hash = match && match[7] ? match[7] : '';
    }
};
globalThis.navigator = { userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36' };
var window = Object.assign(Object.create(null), globalThis);
window.location = new URL("https://www.youtube.com/watch?v=youtubekit-wins");
var document = {};
var self = globalThis;
if (typeof globalThis.structuredClone !== "function") {
    globalThis.structuredClone = (value) => JSON.parse(JSON.stringify(value));
}
