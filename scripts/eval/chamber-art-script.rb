# One Atomic Red Team test as a script for the detonation chamber (scripts/eval/chamber-art.sh). Read as data from
# the pinned atomics; nothing here runs it. The script has, in order:
# - the atomics' own files the test uses ($PathToAtomicsFolder/...), written to /tmp/atomics inside the VM;
# - each prerequisite's get_prereq_command, run only when its prereq_command fails (as Invoke-AtomicTest -GetPrereqs);
# - the test's command, with every #{input} replaced by its default.
# Usage: ruby chamber-art-script.rb ATOMICS-DIR TECHNIQUE TEST-NUMBER > script.sh
require "yaml"

atomics, tech, number = ARGV
test = YAML.safe_load(File.read(File.join(atomics, tech, "#{tech}.yaml")))["atomic_tests"][number.to_i - 1] or exit 1
inputs = (test["input_arguments"] || {}).transform_values { |v| v["default"].to_s }
fill = lambda do |text|
  out = text.to_s.dup
  inputs.each { |k, v| out = out.gsub("\#{#{k}}", v) }
  out.gsub("$PathToAtomicsFolder", "/tmp/atomics").gsub("PathToAtomicsFolder", "/tmp/atomics")
end

command = fill.call(test["executor"]["command"])
prereqs = (test["dependencies"] || []).map do |d|
  "if ! ( #{fill.call(d["prereq_command"]).strip} ) >/dev/null 2>&1; then\n( #{fill.call(d["get_prereq_command"]).strip}\n)\nfi"
end

files = (prereqs + [command]).join("\n").scan(%r{/tmp/atomics/([A-Za-z0-9._/-]+)}).flatten.uniq
# macOS ships Ruby 2.6: no filter_map.
copies = files.map do |rel|
  path = File.join(atomics, rel)
  next unless File.file?(path) && File.size(path) < 200_000 && !rel.split("/").include?("..")
  body = File.binread(path)
  next unless body.valid_encoding? && body.force_encoding("UTF-8").valid_encoding? && !body.include?("MACX_ATOMICS_EOF")
  "mkdir -p '/tmp/atomics/#{File.dirname(rel)}'\ncat > '/tmp/atomics/#{rel}' <<'MACX_ATOMICS_EOF'\n#{body.chomp}\nMACX_ATOMICS_EOF"
end.compact

shell = { "bash" => "/bin/bash", "zsh" => "/bin/zsh" }.fetch(test["executor"]["name"], "/bin/sh")
puts "#!#{shell}"
puts "# Atomic Red Team #{tech} ##{number}: #{test["name"]}"
puts copies unless copies.empty?
puts prereqs unless prereqs.empty?
puts command
