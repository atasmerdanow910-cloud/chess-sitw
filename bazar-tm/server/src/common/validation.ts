import { Transform } from 'class-transformer';

/** Trims surrounding spaces of string fields before validation. */
export const Trim = () => Transform(({ value }: { value: unknown }) => (typeof value === 'string' ? value.trim() : value));

/** Names and titles: letters, digits, punctuation and spaces, but no control or invisible characters. */
export const PRINTABLE = /^[^\p{Cc}\p{Cf}\p{Zl}\p{Zp}]+$/u;

/** The same, but may be empty (to clear an optional field). */
export const PRINTABLE_OR_EMPTY = /^[^\p{Cc}\p{Cf}\p{Zl}\p{Zp}]*$/u;

/** Text with line breaks (descriptions, comments) but without other control characters. */
export const MULTILINE = /^(?:[\t\n\r]|[^\p{Cc}])*$/u;
