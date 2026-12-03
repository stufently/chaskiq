const { collectUpdates } = require('@lerna/collect-updates');
const { PackageGraph } = require('@lerna/package-graph');
const { Project } = require('@lerna/project');

const project = new Project(process.cwd());
const packages = project.getPackagesSync();
const graph = new PackageGraph(packages);
const { command = {} } = project.config;
const options = { ...project.config, ...command.publish, ...command.version, ...command.changed };
const changed = collectUpdates(packages, graph, { cwd: project.rootPath }, options);

for (const { pkg } of changed) {
  if (options.all || !pkg.private) console.log(pkg.name);
}
