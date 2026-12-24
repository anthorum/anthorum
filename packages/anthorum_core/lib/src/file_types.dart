/// The names of Anthorum's own file types. Files are written with the first
/// name of each list; the others are from before 0.49.1 and still open.
const packFileExtensions = ['anthorumpack', 'tylogpack'];
const shareFileExtensions = ['anthorumshare', 'tylogshare'];

bool _hasExtension(String name, List<String> extensions) {
  final lower = name.toLowerCase();
  return extensions.any((extension) => lower.endsWith('.$extension'));
}

bool isPackFileName(String name) => _hasExtension(name, packFileExtensions);

bool isShareFileName(String name) => _hasExtension(name, shareFileExtensions);
