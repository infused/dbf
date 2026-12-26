# frozen_string_literal: true

if RUBY_ENGINE == 'ruby'
  require 'simplecov'
  SimpleCov.start
  # Enforce only in CI so running a single spec file locally doesn't fail
  SimpleCov.minimum_coverage 99 if ENV['CI']
end

require 'dbf'
require 'yaml'
require 'rspec'
require 'fileutils'

RSpec.configure do |config|
  config.disable_monkey_patching!
  config.warnings = true
  config.order = :random

  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end
end

def fixture_path
  @fixture_path ||= File.join(File.dirname(__FILE__), 'fixtures')
end

def fixture(filename)
  File.join(fixture_path, filename)
end

# An IO-like object exposing only #read, #seek, and #pos — the contract
# DBF::Table.new documents for its data argument — with no #size.
class SizelessIO
  def initialize(io)
    @io = io
  end

  def read(*args)
    @io.read(*args)
  end

  def seek(*args)
    @io.seek(*args)
  end

  def pos
    @io.pos
  end
end
