/**
 * Search keys for product titles and shop names.
 *
 * The key is computed here, not in SQL, so it is the same whatever locale the database was
 * created with (lower() in a "C" database leaves Cyrillic letters unchanged). Both the stored
 * key and the typed query go through the same function:
 *  - letters are lower-cased: "Телефон" and "телефон" match;
 *  - accents are dropped, so people without a Turkmen keyboard still find things:
 *    "ayakgap" finds "Aýakgap", "cagalar" finds "Çagalar"; in Russian "ё" matches "е";
 *  - runs of spaces become one space.
 */
export function searchKey(text: string): string {
  return text
    .normalize('NFD')
    .replace(/\p{M}+/gu, '')
    .toLowerCase()
    .replace(/\s+/g, ' ')
    .trim();
}

/** LIKE pattern "contains text": %, _ and \ typed by the user match themselves, not anything. */
export function likeContains(text: string): string {
  return `%${text.replace(/[\\%_]/g, (c) => `\\${c}`)}%`;
}
