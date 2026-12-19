/// Follow only the canonical read-only page proven by a personal Portal link.
/// Portal may append a navigation context/history parameter to these links.
/// Neither its name nor its value is needed to look up the verified edition.
Uri? portalCoursePage(Uri base, String? raw, {bool fiche = false}) {
  if (raw == null || raw.trim().isEmpty) return null;
  final href = Uri.tryParse(raw);
  if (href == null) return null;
  final target = base.resolveUri(href);
  final path = fiche
      ? '/intranet/education/visualiza_ficha_uc_v10.aspx'
      : '/intranet/educacao/ver_edicoes_disciplina.aspx';
  final key = fiche ? 'cde' : 'id';
  // Reject ambiguous keys (including case variants interpreted alike by ASP.NET).
  final ids = target.queryParametersAll.entries
      .where((entry) => entry.key.toLowerCase() == key)
      .expand((entry) => entry.value)
      .toList();
  if (target.scheme != 'https' ||
      target.host != 'portal.isep.ipp.pt' ||
      target.hasPort ||
      target.userInfo.isNotEmpty ||
      target.path.toLowerCase() != path ||
      ids.length != 1 ||
      !RegExp(r'^\d{1,12}$').hasMatch(ids.single)) {
    return null;
  }
  return Uri.https('portal.isep.ipp.pt', path, {key: ids.single});
}
