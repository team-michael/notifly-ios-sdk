Pod::Spec.new do |s|
  s.name             = 'notifly_core'
  s.version          = '2.10.0'
  s.summary          = 'Notifly shared Core SDK.'

  s.description      = <<-DESC
  Shared core used by Notifly platform SDKs.
  DESC

  s.homepage         = 'https://github.com/team-michael/notifly-ios-sdk'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = { 'Grey Box Inc.' => 'team@greyboxhq.com' }
  s.source           = {
    :http => "https://github.com/team-michael/notifly-ios-sdk/releases/download/#{s.version}/NotiflyCore.xcframework.zip",
    # Updated together with the SwiftPM checksum by prepare_kmp_core_release.rb.
    :sha256 => 'ecab003348741187cefc17591508afa5d62ed1e6bc425d4a1b131636fe480991'
  }

  # A Git Podfile source checks out the repo instead of downloading s.source.
  s.prepare_command  = <<~CMD
    if [ ! -d NotiflyCore.xcframework ]; then
      archive=$(mktemp)
      trap 'rm -f "$archive"' EXIT
      curl --fail --location --silent --show-error --retry 3 \\
        --output "$archive" '#{s.source.fetch(:http)}'
      printf '%s  %s\\n' '#{s.source.fetch(:sha256)}' "$archive" | shasum -a 256 --check
      unzip -q "$archive" 'NotiflyCore.xcframework/*'
    fi
  CMD

  s.ios.deployment_target = '15.0'
  s.swift_versions = '5.0'
  s.vendored_frameworks = 'NotiflyCore.xcframework'
end
