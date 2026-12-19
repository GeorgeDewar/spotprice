#!/usr/bin/env ruby
# frozen_string_literal: true

# Builds the static site into dist/:
#   - copies everything in site/
#   - downloads the last ~13 months of price and generation data from EMI (cached in tmp/emi/)
#   - writes dist/data/prices/<NODE>.csv, dist/data/generation.csv and dist/data/meta.json
#
# Usage: ruby scripts/build.rb [--offline]
#   --offline  use only files already in the cache, never download

require "csv"
require "date"
require "fileutils"
require "json"
require "net/http"
require "time"
require "uri"

ROOT = File.expand_path("..", __dir__)
SITE_DIR = File.join(ROOT, "site")
DIST_DIR = File.join(ROOT, "dist")
CACHE_DIR = File.join(ROOT, "tmp", "emi")
NODES_CSV = File.join(ROOT, "data", "nodes.csv")

EMI_BASE = "https://www.emi.ea.govt.nz/Wholesale/Datasets"
PRICES_MONTH_URL = "#{EMI_BASE}/DispatchAndPricing/FinalEnergyPrices/ByMonth/%s_FinalEnergyPrices.csv"
PRICES_DAY_URL = "#{EMI_BASE}/DispatchAndPricing/FinalEnergyPrices/%s_FinalEnergyPrices.csv"
GENERATION_MONTH_URL = "#{EMI_BASE}/Generation/Generation_MD/%s_Generation_MD.csv"

OFFLINE = ARGV.include?("--offline")
WANTED_FILES = []

def log(msg)
  $stdout.puts msg
  $stdout.flush
end

# Returns the local path of a cached EMI file, downloading it if needed. Returns nil if it isn't published (404).
# Published files never change, so anything already in the cache is used as-is.
def fetch(url)
  path = File.join(CACHE_DIR, File.basename(URI(url).path))
  WANTED_FILES << path
  return path if File.exist?(path)
  return nil if OFFLINE

  uri = URI(url)
  5.times do
    response = Net::HTTP.get_response(uri)
    case response
    when Net::HTTPRedirection
      uri = URI.join(uri.to_s, response["location"])
    when Net::HTTPSuccess
      FileUtils.mkdir_p(CACHE_DIR)
      File.binwrite("#{path}.part", response.body)
      File.rename("#{path}.part", path)
      log "  downloaded #{File.basename(path)} (#{response.body.bytesize / 1024} KiB)"
      return path
    when Net::HTTPNotFound
      return nil
    else
      raise "HTTP #{response.code} fetching #{uri}"
    end
  end
  raise "Too many redirects fetching #{url}"
end

# Go back 13 months to make sure there are 12 full months of data. Last month's file normally appears early in the
# next month; until then, and for the current month, fall back to the daily files.
today = Date.today
months = (0..13).map { |i| (today << (13 - i)).then { |d| Date.new(d.year, d.month, 1) } }

log "Fetching price data..."
price_files = []
months.each do |month|
  if (path = fetch(format(PRICES_MONTH_URL, month.strftime("%Y%m"))))
    price_files << path
  else
    (month..[month.next_month - 1, today].min).each do |day|
      path = fetch(format(PRICES_DAY_URL, day.strftime("%Y%m%d")))
      price_files << path if path
    end
  end
end
raise "No price data found" if price_files.empty?

log "Fetching generation data..."
generation_files = months.filter_map { |month| fetch(format(GENERATION_MONTH_URL, month.strftime("%Y%m"))) }

# Drop cached files that have fallen out of the window (and daily files superseded by a monthly one)
(Dir[File.join(CACHE_DIR, "*.csv")] - WANTED_FILES).each { |path| File.delete(path) }

# The 12-month window ends on the latest date we have prices for, which is in the most recent file
to = File.foreach(price_files.last).drop(1).map { |line| line[0, 10] }.max.then { |s| Date.iso8601(s) }
from = (to << 12) + 1
from_s = from.iso8601
to_s = to.iso8601
log "Window: #{from_s} to #{to_s}"

FileUtils.rm_rf(DIST_DIR)
FileUtils.cp_r(SITE_DIR, DIST_DIR)
prices_dir = File.join(DIST_DIR, "data", "prices")
FileUtils.mkdir_p(prices_dir)

# Prices: one CSV per node. Plain splitting is much faster than CSV.parse here: the files are large and contain only
# dates, codes and numbers.
log "Writing price data..."
outputs = {}
price_files.each do |path|
  File.foreach(path).with_index do |line, i|
    next if i.zero?

    date, period, node, price = line.chomp.split(",")
    next if date < from_s || date > to_s || period.to_i > 48 # skip the extra periods on daylight-saving days

    out = outputs[node] ||= File.open(File.join(prices_dir, "#{node}.csv"), "w").tap { |f| f.write("date,period,price\n") }
    out.write("#{date},#{period},#{price}\n")
  end
end
outputs.each_value(&:close)

# Generation: total quantity (kWh) by date, period and fuel, with co-generation plants counted separately.
# Newer EMI records use different codes for the same fuels, so map them onto the ones the chart knows. Anything
# unrecognised is counted as Other. These must match generationSources in site/js/generation.js.
FUELS = %w[Wind Solar Hydro Geo Cogen Gas Coal Diesel Battery Other].freeze
FUEL_ALIASES = { "GEO" => "Geo", "WIN" => "Wind", "HYD" => "Hydro", "SOL" => "Solar", "ELE" => "Battery" }.freeze
log "Writing generation data..."
generation = Hash.new(0)
generation_files.each do |path|
  CSV.foreach(path, headers: true) do |row|
    date = row["Trading_Date"]
    next if date < from_s || date > to_s

    fuel = row["Tech_Code"] == "Cogen" ? "Cogen" : FUEL_ALIASES.fetch(row["Fuel_Code"], row["Fuel_Code"])
    fuel = "Other" unless FUELS.include?(fuel)
    (1..48).each do |period|
      quantity = row["TP#{period}"]&.strip
      generation[[date, period, fuel]] += Rational(quantity) unless quantity.nil? || quantity.empty?
    end
  end
end
# Write a row for every fuel in every period, zero if there was none: the chart's averages count rows, so a fuel
# missing from some periods would otherwise skew them
generation_dates = generation.keys.map(&:first).uniq.sort
CSV.open(File.join(DIST_DIR, "data", "generation.csv"), "w") do |csv|
  csv << %w[date period fuel quantity]
  generation_dates.product((1..48).to_a, FUELS).each do |key|
    quantity = generation[key]
    csv << [*key, quantity.denominator == 1 ? quantity.to_i : quantity.to_f.round(3)]
  end
end

# Metadata: the date window and the nodes that have price data, with names where we know them
names = CSV.foreach(NODES_CSV, headers: true).to_h { |row| [row["GXP/GIP"], row["Name"]] }
meta = {
  from: from_s,
  to: to_s,
  generated_at: Time.now.utc.iso8601,
  nodes: outputs.keys.sort.map { |code| { code: code, name: names[code] } }
}
File.write(File.join(DIST_DIR, "data", "meta.json"), JSON.generate(meta))

log "Done: #{outputs.size} nodes, #{generation.size} generation rows, output in #{DIST_DIR}"
