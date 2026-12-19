// Shared by the static pages: loads data/meta.json (the 12-month date window and the list of nodes, written by
// scripts/build.rb), sets the FROM and TO globals the charts use, and fills in any .data-from / .data-to text.
var FROM, TO;

function loadMeta(callback) {
  d3.json('/data/meta.json', function(error, meta) {
    if (error) return showLoadError();

    FROM = meta.from;
    TO = meta.to;
    var parse = d3.time.format('%Y-%m-%d').parse;
    var format = d3.time.format('%B %Y');
    $('.data-from').text(format(parse(FROM)));
    $('.data-to').text(format(parse(TO)));
    callback(meta);
  });
}

function showLoadError() {
  NProgress.done();
  $('.subheading').after(
    '<div class="alert alert-danger">Sorry, the data could not be loaded. Please try again later.</div>');
}
