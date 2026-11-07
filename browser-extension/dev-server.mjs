import { createServer } from "node:http";
import { readFile } from "node:fs/promises";

const html = await readFile(new URL("tests/fixtures/login.html", import.meta.url));
const server = createServer((request, response) => {
  if (request.method !== "GET") { response.writeHead(405); response.end(); return; }
  response.writeHead(200, { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" });
  response.end(html);
});
server.listen(8123, "127.0.0.1", () => console.log("Synthetic sign-in: http://127.0.0.1:8123 (Ctrl+C to stop)"));
