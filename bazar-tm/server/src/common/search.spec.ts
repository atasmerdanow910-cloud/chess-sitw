import { likeContains, searchKey } from './search';

describe('searchKey', () => {
  it('ignores letter case in Russian, Turkmen and Latin', () => {
    expect(searchKey('ЧЕХОЛ для Телефона')).toBe('чехол для телефона');
    expect(searchKey('Redmi NOTE 14')).toBe('redmi note 14');
  });

  it('lets people without a Turkmen keyboard find Turkmen words', () => {
    expect(searchKey('Ýüpek köýnek')).toBe('yupek koynek');
    expect(searchKey('Çagalar üçin')).toBe('cagalar ucin');
    expect(searchKey('Aýakgaplar, Öý, Şäher, Žurnal, Täze ňe')).toBe('ayakgaplar, oy, saher, zurnal, taze ne');
  });

  it('treats "ё" as "е" in Russian', () => {
    expect(searchKey('Ёлочная игрушка')).toBe(searchKey('елочная игрушка'));
  });

  it('collapses spaces and trims', () => {
    expect(searchKey('  Power   bank \n 20 000 ')).toBe('power bank 20 000');
  });

  it('gives the same key for a title and the typed query, whatever was typed', () => {
    const title = searchKey('Aýakgap «Merjen» — täze');
    expect(title.includes(searchKey('AYAKGAP'))).toBe(true);
    expect(title.includes(searchKey('täze'))).toBe(true);
  });
});

describe('likeContains', () => {
  it('wraps the text in % for "contains"', () => {
    expect(likeContains('чехол')).toBe('%чехол%');
  });

  it('makes %, _ and \\ typed by the user match only themselves', () => {
    expect(likeContains('100%_a\\b')).toBe('%100\\%\\_a\\\\b%');
  });
});
