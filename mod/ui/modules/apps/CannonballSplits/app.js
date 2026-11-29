// Splits table and pace markers. The splits table refreshes every 5 s (not
// every frame) to keep the UI cheap; markers come with the HUD state.
angular.module('beamng.apps')
.directive('cannonballSplits', [function () {
  function lua(cmd) { bngApi.engineLua('extensions.load("cannonball_main"); ' + cmd); }
  function pad(n) { return (n < 10 ? '0' : '') + n; }
  function dur(s) {
    if (s === null || s === undefined) { return '--'; }
    var neg = s < 0; s = Math.round(Math.abs(s));
    return (neg ? '-' : '+') + Math.floor(s / 3600) + ':' + pad(Math.floor(s % 3600 / 60));
  }
  function hms(s) { s = Math.round(s || 0); return Math.floor(s / 3600) + ':' + pad(Math.floor(s % 3600 / 60)) + ':' + pad(s % 60); }
  return {
    template:
      '<div style="color:#fff;background:rgba(0,0,0,0.6);padding:6px;border-radius:4px;font-size:11px;' +
      'height:100%;box-sizing:border-box;overflow-y:auto;font-family:monospace;">' +
      '  <div>' +
      '    <button ng-repeat="d in dims" ng-click="pick(d)" ng-style="{fontWeight: d === dim ? \'bold\' : \'normal\'}">{{d}}</button>' +
      '  </div>' +
      '  <table style="width:100%;border-collapse:collapse;">' +
      '    <tr><th style="text-align:left;">{{dim}}</th><th ng-repeat="c in cols">{{names[c] || c}}</th></tr>' +
      '    <tr ng-repeat="r in rows"><td>{{r.key}}</td><td ng-repeat="c in cols" style="text-align:right;">{{fmt(c, r[c])}}</td></tr>' +
      '  </table>' +
      '  <div style="margin-top:6px;font-weight:bold;">Markers</div>' +
      '  <div ng-repeat="m in markers" ng-style="{color: m.gap < 0 ? \'#a5d6a7\' : \'#ef9a9a\'}">' +
      '    {{dur(m.gap)}} {{m.label}}<span ng-if="m.estimate"> (est.)</span></div>' +
      '</div>',
    replace: true,
    restrict: 'EA',
    link: function (scope) {
      scope.dims = ['state', 'leg', 'day', 'driver'];
      scope.dim = 'state';
      scope.rows = []; scope.cols = []; scope.markers = [];
      scope.names = { time: 'Time', distance: 'mi', average: 'avg', moving: 'mov', top: 'top', fuel: 'gal', stops: 'stops',
        crashes: 'crash', tickets: 'tix', stopped: 'stopped' };
      scope.dur = dur;
      scope.fmt = function (c, v) {
        if (v === undefined || v === null) { return ''; }
        if (c === 'time' || c === 'stopped') { return hms(v); }
        if (typeof v === 'number') { return v % 1 === 0 ? v : v.toFixed(1); }
        return v;
      };
      scope.pick = function (d) { scope.dim = d; lua('cannonball_main.uiSplits("' + d + '")'); };
      scope.$on('CannonballSplits', function (e, data) {
        scope.$evalAsync(function () { scope.rows = data.rows || []; scope.cols = data.columns || []; });
      });
      scope.$on('CannonballState', function (e, data) {
        scope.$evalAsync(function () { scope.markers = (data && data.markers) || []; });
      });
      var timer = setInterval(function () { lua('cannonball_main.uiSplits("' + scope.dim + '")'); }, 5000);
      scope.$on('$destroy', function () { clearInterval(timer); });
      scope.pick('state');
    }
  };
}]);
