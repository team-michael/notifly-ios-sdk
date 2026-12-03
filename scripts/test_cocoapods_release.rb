#!/usr/bin/env ruby

require 'minitest/autorun'
require 'yaml'

class CocoaPodsReleaseTest < Minitest::Test
  def setup
    @workflow = YAML.load_file(File.expand_path('../.github/workflows/release.yml', __dir__))
    @steps = @workflow.fetch('jobs').fetch('release').fetch('steps')
  end

  def test_release_workflow_has_no_trunk_publication
    triggers = @workflow.fetch('on') { @workflow.fetch(true) }
    inputs = triggers.fetch('workflow_dispatch').fetch('inputs')

    refute inputs.key?('skip_cocoapods')
    refute @steps.any? { |step| step.fetch('run', '').include?('pod trunk push') }
  end

  def test_github_release_publishes_the_pinned_tag_and_core_archive_together
    release = @steps.find { |step| step['name'] == 'Create Release' }.fetch('with')

    assert_equal '${{ github.event.inputs.version }}', release.fetch('tag')
    assert_equal '${{ steps.release_commit.outputs.sha }}', release.fetch('commit')
    assert_equal 'build/release/NotiflyCore.xcframework.zip', release.fetch('artifacts')
    assert_equal true, release.fetch('artifactErrorsFailBuild')
  end
end
