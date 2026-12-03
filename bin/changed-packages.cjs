const { collectUpdates } = require('@lerna/collect-updates');
const { PackageGraph } = require('@lerna/package-graph');
const { Project } = require('@lerna/project');

const project = new Project(process.cwd());
const packages = project.getPackagesSync();
const graph = new PackageGraph(packages);
const changed = collectUpdates(packages, graph, { cwd: project.rootPath }, project.config);

for (const { pkg } of changed) {
  if (!pkg.private) console.log(pkg.name);
}
