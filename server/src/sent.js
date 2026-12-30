// What a request carries, read with a limit: nothing is read to its end only to find out that
// it is too long.

/// The bytes sent, or null when they are more than `most`.
export async function sentBytes(request, most) {
  if (Number(request.headers.get('Content-Length') || 0) > most) return null;
  if (!request.body) return new Uint8Array(0);
  const reader = request.body.getReader();
  const parts = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.length;
    if (size > most) {
      await reader.cancel().catch(() => null);
      return null;
    }
    parts.push(value);
  }
  const all = new Uint8Array(size);
  let at = 0;
  for (const part of parts) {
    all.set(part, at);
    at += part.length;
  }
  return all;
}

/// What was sent, read as JSON: null when there is nothing, when it is not JSON and when it is
/// longer than `most`.
export async function sentJSON(request, most) {
  try {
    const bytes = await sentBytes(request, most);
    return bytes && bytes.length ? JSON.parse(new TextDecoder().decode(bytes)) : null;
  } catch {
    return null;
  }
}
