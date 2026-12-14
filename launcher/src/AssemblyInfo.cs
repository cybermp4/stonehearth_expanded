// AssemblyInfo.cs - the launcher exe's Windows version resource (Explorer > Properties > Details). User 2026-12-06: "The
// launcher version can be bumped for version 1.0"; until then the exe had none, so Windows showed File version 0.0.0.0
// and no product name. Everything comes from Product (Util.cs): File description "Stonehearth Expanded launcher", Product
// name Product.Name, File version Product.FileVersion (numeric, so it is kept next to Product.Version; offline_test checks
// the two agree and reads both back from the built exe), Product version "<DisplayName> (<Version>)", e.g. "1.0 (1.0.0)".
// AssemblyVersion is left at its default: nothing of the launcher depends on it, and it changes no file Windows shows.
// The payload tool (shexp_payload.exe, not shipped) is built without this file.
using System.Reflection;

[assembly: AssemblyTitle(ShExp.Product.Name + " launcher")]
[assembly: AssemblyDescription(ShExp.Product.Name + " launcher")]
[assembly: AssemblyProduct(ShExp.Product.Name)]
[assembly: AssemblyFileVersion(ShExp.Product.FileVersion)]
[assembly: AssemblyInformationalVersion((ShExp.Product.DisplayName == "" ? ShExp.Product.Version : ShExp.Product.DisplayName) + " (" + ShExp.Product.Version + ")")]   // (no name: the version twice)
