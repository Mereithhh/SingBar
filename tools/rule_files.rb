# frozen_string_literal: true
require 'digest/sha2'

# Validators live inside the active snapshot. Never accept a file just because
# its name matches a previous rule set. The source can change or be reordered.
class RuleFiles
  LIMIT = 16_777_216
  def initialize(previous)
    @previous = previous
    @cache = {}
    return unless previous
    path = File.join(previous, 'meta.json')
    return unless File.file?(path)
    records = JSON.parse(File.read(path))['ruleFiles']
    @cache = records if records.is_a?(Hash)
  rescue SystemCallError, JSON::ParserError, TypeError
    @cache = {}
  end

  def valid_tag?(tag)
    tag.is_a?(String) && tag.match?(/\A(?:W\/)?"[!\x23-\x7e]{1,256}"\z/)
  end

  def cached(key)
    record = @cache[key]
    return unless record.is_a?(Hash) && valid_tag?(record['etag'])
    number = record['index']
    return unless number.is_a?(Integer) && number.between?(0,31)
    file = File.join(@previous, "rules-#{number}.srs")
    return unless File.file?(file) && !File.symlink?(file) && File.owned?(file)
    bytes = File.binread(file,LIMIT+1)
    return unless bytes && bytes.size <= LIMIT && bytes.start_with?('SRS')
    return unless Digest::SHA256.hexdigest(bytes) == record['digest']
    [bytes,record['etag'],record]
  rescue SystemCallError
    nil
  end

  def save_one(rule, index, directory)
    uri = URI(rule.fetch('url'))
    key = Digest::SHA256.hexdigest(uri.to_s)
    bytes, etag = cached(key)
    data, response_tag = yield(uri,etag)
    raise SyncError, '无法验证已缓存的规则' if !data && !bytes
    data ||= bytes
    raise SyncError, '规则库格式无效' unless data.start_with?('SRS') && data.bytesize <= LIMIT
    file = "rules-#{index}.srs"
    File.open(File.join(directory,file),'wx',0600) { |f| f.write(data) }
    rule.replace('type'=>'local','tag'=>rule.fetch('tag'),'format'=>'binary','path'=>file)
    return unless valid_tag?(response_tag)
    [key,{'index'=>index,'etag'=>response_tag,'digest'=>Digest::SHA256.hexdigest(data)}]
  end

  def stage(sets,directory,&request)
    raise SyncError, '规则库数量异常' unless sets.size.between?(1,32)
    records = {}
    sets.each_slice(4).with_index do |slice,n|
      workers = slice.each_with_index.map do |rule,i|
        Thread.new { save_one(rule,n*4+i,directory,&request) }
      end
      begin
        workers.map(&:value).compact.each { |key,rec| records[key] = rec }
      ensure
        workers.each { |worker| worker.join rescue nil }
      end
    end
    records
  end
end
