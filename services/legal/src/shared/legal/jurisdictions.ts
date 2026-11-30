export const AUSTRALIAN_JURISDICTIONS = [
  'Australia — Commonwealth',
  'Australia — New South Wales',
  'Australia — Victoria',
  'Australia — Queensland',
  'Australia — Western Australia',
  'Australia — South Australia',
  'Australia — Tasmania',
  'Australia — Australian Capital Territory',
  'Australia — Northern Territory',
] as const

export const JURISDICTION_PRESETS = [
  ...AUSTRALIAN_JURISDICTIONS,
  'United Kingdom',
  'European Union',
  'United States',
  'New Zealand',
  'Other / selected by user',
] as const

export const BUILT_IN_SOURCE_REGISTERS = [
  { id: 'au-commonwealth', jurisdiction: 'Australia — Commonwealth', label: 'Federal Register of Legislation', host: 'legislation.gov.au', kind: 'official' as const },
  { id: 'au-victoria', jurisdiction: 'Australia — Victoria', label: 'Victorian legislation', host: 'legislation.vic.gov.au', kind: 'official' as const },
  { id: 'uk-legislation', jurisdiction: 'United Kingdom', label: 'UK legislation primary records', host: 'www.legislation.gov.uk', kind: 'official' as const },
  { id: 'eu-eur-lex', jurisdiction: 'European Union', label: 'EUR-Lex official publications', host: 'eur-lex.europa.eu', kind: 'official' as const },
] as const
