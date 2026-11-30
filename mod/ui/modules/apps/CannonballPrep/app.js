// Route prep and glitch inspector. Shows cannonball_prep's "CannonballPrep"
// view (once a second) and calls its actions.
angular.module('beamng.apps')
.directive('cannonballPrep', [function () {
  function lua(cmd) { bngApi.engineLua('extensions.load("cannonball_prep"); ' + cmd); }
  function luaStr(s) { return '"' + String(s).replace(/\\/g, '\\\\').replace(/"/g, '\\"') + '"'; }
  var colours = { blocking: '#ef9a9a', warning: '#ffe082', info: '#b0bec5' };
  return {
    template:
      '<div style="color:#fff;background:rgba(0,0,0,0.65);padding:8px;border-radius:4px;font-size:12px;' +
      'height:100%;box-sizing:border-box;overflow-y:auto;">' +
      '  <div style="font-weight:bold;font-size:14px;">Route prep</div>' +
      '  <div>Phase: {{v.phase}}<span ng-if="v.leg"> (leg {{v.leg}} of {{v.legs}})</span></div>' +
      '  <div ng-if="v.error" style="color:#ef9a9a;">{{v.error}}</div>' +
      '  <div ng-if="v.progress">Hops {{v.progress.done}} / {{v.progress.total}} ' +
      '    ({{(v.progress.ratio * 100).toFixed(0)}}%) &middot; {{v.progress.miles.toFixed(0)}} mi &middot; ' +
      '    about {{(v.progress.etaSeconds / 60).toFixed(0)}} min left</div>' +
      '  <div ng-if="v.stations !== undefined">Gas stations found: {{v.stations}}</div>' +
      '  <div ng-if="v.summary" ng-style="{color: v.summary.cleared ? \'#a5d6a7\' : \'#ffb74d\'}">' +
      '    {{v.summary.cleared ? "Route cleared" : "Not cleared"}}: {{v.summary.blocking}} blocking, ' +
      '    {{v.summary.warning}} warnings, {{v.summary.patched || 0}} smoothed, {{v.summary.fixed}} fixed, ' +
      '    {{v.summary.waived}} waived</div>' +
      '  <div ng-if="v.fixes">Road fixes: {{v.fixes}} stretches get smoothing plates (dips, lips, holes).</div>' +
      '  <div ng-if="!v.canPrep" style="color:#ffb74d;">Stage a run first. Prep runs before the clock starts.</div>' +
      '  <button ng-click="call(\'start()\')" ng-disabled="!v.canPrep">Start</button>' +
      '  <button ng-click="call(\'pause()\')">Pause</button>' +
      '  <button ng-click="call(\'resume()\')" ng-disabled="!v.canPrep">Resume</button>' +
      '  <div style="margin-top:6px;font-weight:bold;" ng-if="v.spots.length">Spots</div>' +
      '  <div ng-repeat="s in v.spots" style="border-top:1px solid #444;padding:2px 0;">' +
      '    <span ng-style="{color: colours[s.severity]}">{{s.severity}}</span> ' +
      '    mi {{s.miles.toFixed(1)}}: {{s.text}} <i>({{s.status}})</i><br/>' +
      '    <button ng-click="call(\'goTo(\' + q(s.id) + \')\')">Go</button>' +
      '    <button ng-click="call(\'recheck(\' + q(s.id) + \')\')">Re-check</button>' +
      '    <button ng-click="call(\'waive(\' + q(s.id) + \')\')">Waive</button>' +
      '    <button ng-click="call(\'report(\' + q(s.id) + \')\')">Report</button>' +
      '  </div>' +
      '</div>',
    replace: true,
    restrict: 'EA',
    link: function (scope) {
      scope.v = { phase: 'idle', spots: [] };
      scope.colours = colours;
      scope.q = luaStr;
      scope.call = function (fn) { lua('cannonball_prep.' + fn); };
      scope.$on('CannonballPrep', function (event, data) {
        scope.$evalAsync(function () { scope.v = data || { phase: 'idle', spots: [] }; });
      });
      lua('cannonball_prep.uiRefresh()');
    }
  };
}]);
