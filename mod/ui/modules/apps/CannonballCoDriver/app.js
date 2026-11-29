// Co-driver app. Calls cannonball_mp; shows its "CannonballMP" view.
angular.module('beamng.apps')
.directive('cannonballCodriver', [function () {
  function lua(cmd) { bngApi.engineLua('extensions.load("cannonball_mp"); ' + cmd); }
  function luaStr(s) { return '"' + String(s).replace(/\\/g, '\\\\').replace(/"/g, '\\"') + '"'; }
  return {
    template:
      '<div style="color:#fff;background:rgba(0,0,0,0.65);padding:8px;border-radius:4px;font-size:12px;' +
      'height:100%;box-sizing:border-box;overflow-y:auto;">' +
      '  <div style="font-weight:bold;">Co-driver</div>' +
      '  <div ng-if="!m.available && !m.active" style="color:#ffb74d;">Join a BeamMP server to co-drive.</div>' +
      '  <div ng-if="!m.active">' +
      '    <button ng-click="call(\'host()\')" style="width:49%;">Open seat (driver)</button>' +
      '    <button ng-click="call(\'join()\')" style="width:49%;">Ride along</button>' +
      '  </div>' +
      '  <div ng-if="m.active">' +
      '    <div>You: {{m.role}} &middot; partner: {{m.partner || "waiting..."}}</div>' +
      '    <div ng-if="m.swap">Swap: {{m.swap.step}}<span ng-if="m.swap.left !== undefined"> ({{m.swap.left.toFixed(0)}} s)</span></div>' +
      '    <div style="margin-top:4px;font-weight:bold;">Tools</div>' +
      '    <button ng-click="tool(\'refuel\')">Refuel</button>' +
      '    <button ng-click="tool(\'repair\')">Repair</button>' +
      '    <button ng-click="tool(\'setGps\')">Set GPS</button>' +
      '    <button ng-click="tool(\'nextLeg\')">Next leg</button>' +
      '    <button ng-click="tool(\'lights\', {off: true})">Lights off</button>' +
      '    <button ng-click="tool(\'lights\', {off: false})">Lights on</button>' +
      '    <button ng-click="tool(\'spotter\', {text: \'police ahead\'})">Call: police ahead</button>' +
      '    <button ng-click="tool(\'reportGlitch\')">Report a bug</button>' +
      '    <div style="margin-top:4px;font-weight:bold;">Swap drivers</div>' +
      '    <button ng-click="call(\'requestSwap()\')">Ask to swap</button>' +
      '    <button ng-click="call(\'acceptSwap()\')">Accept swap</button>' +
      '    <button ng-click="call(\'leave()\')">Leave</button>' +
      '    <div ng-repeat="(name, secs) in m.driverTime" style="font-size:11px;">{{name}} drove {{(secs/3600).toFixed(1)}} h</div>' +
      '  </div>' +
      '</div>',
    replace: true,
    restrict: 'EA',
    link: function (scope) {
      scope.m = { active: false };
      scope.call = function (fn) { lua('cannonball_mp.' + fn + '; cannonball_mp.uiRefresh()'); };
      scope.tool = function (name, args) {
        lua('cannonball_mp.tool(' + luaStr(name) + ', ' + (args ? 'require("cannonball/core/json").decode(' +
          luaStr(JSON.stringify(args)) + ')' : 'nil') + ')');
      };
      scope.$on('CannonballMP', function (event, data) { scope.$evalAsync(function () { scope.m = data || {}; }); });
      var timer = setInterval(function () { lua('cannonball_mp.uiRefresh()'); }, 1000);
      scope.$on('$destroy', function () { clearInterval(timer); });
    }
  };
}]);
