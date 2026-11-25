/// Text normalization shared by county public-record lookups.
///
/// Counties publish the same parcel number and situs address under different
/// punctuation, casing, and HTML escaping, so resolvers compare values through
/// these helpers instead of comparing raw strings.
library;

final _nonDigits = RegExp(r'[^0-9]');
final _nonAlphanumeric = RegExp(r'[^A-Z0-9]+');
final _runsOfWhitespace = RegExp(r'\s+');

/// The digits in [value], with separators, letters, and spacing removed.
///
/// Used for numeric county forms and ZIP codes. Parcel cache identities use
/// [normalizeApn] so an alphanumeric suffix remains significant.
String digitsOnly(String value) => value.replaceAll(_nonDigits, '');

/// [value] upper-cased with every run of punctuation collapsed to one space.
String normalizeForMatching(String value) => value
    .toUpperCase()
    .replaceAll(_nonAlphanumeric, ' ')
    .replaceAll(_runsOfWhitespace, ' ')
    .trim();

/// The distinct normalized words in [value].
Set<String> matchTokens(String value) => normalizeForMatching(
  value,
).split(' ').where((token) => token.isNotEmpty).toSet();

/// Parcel identifiers preserve letters as well as digits.
String normalizeApn(String value) =>
    value.toUpperCase().replaceAll(_nonAlphanumeric, '');
