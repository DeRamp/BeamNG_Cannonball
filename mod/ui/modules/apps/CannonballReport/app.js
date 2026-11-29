// "Report a bug" UI app. The button asks the game-engine Lua extension
// cannonball_report to build a prefilled GitHub issue link and open it in
// the player's browser. No token is involved.
angular.module('beamng.apps')
.directive('cannonballReport', [function () {
  return {
    template:
      '<div style="padding:6px;color:#fff;background:rgba(0,0,0,0.55);border-radius:4px;">' +
      '  <button ng-click="report()" style="width:100%;padding:6px;cursor:pointer;">Report a bug</button>' +
      '  <div ng-if="hint" style="font-size:11px;margin-top:4px;opacity:0.85;">{{hint}}</div>' +
      '</div>',
    replace: true,
    restrict: 'EA',
    link: function (scope) {
      scope.hint = '';
      scope.report = function () {
        bngApi.engineLua('extensions.load("cannonball_report"); cannonball_report.openReport()');
        scope.hint = 'Opening GitHub in your browser...';
      };
    }
  };
}]);
