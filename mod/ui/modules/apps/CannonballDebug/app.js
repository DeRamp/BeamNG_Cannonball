// Cannonball debug app. Every button calls cannonball_debug (or another
// cannonball_* extension). Shortcuts that change a run mark it DEBUG.
// Later systems add buttons to the `extra` list through the
// CannonballDebugButtons UI event.
angular.module('beamng.apps')
.directive('cannonballDebug', [function () {
  function lua(cmd) {
    bngApi.engineLua('extensions.load("cannonball_main"); extensions.load("cannonball_debug"); ' + cmd);
  }
  return {
    template:
      '<div style="color:#fff;background:rgba(40,0,60,0.7);padding:8px;border-radius:4px;font-size:12px;' +
      'height:100%;box-sizing:border-box;overflow-y:auto;">' +
      '  <div style="font-weight:bold;">Cannonball debug</div>' +
      '  <button ng-click="run(\'cannonball_debug.selfTest()\')" style="width:100%;">Run self-test (copies result)</button>' +
      '  <div ng-if="test" style="margin:4px 0;">' +
      '    <div><b>{{test.passed}} / {{test.total}} passed</b></div>' +
      '    <div ng-repeat="r in test.results" ng-style="{color: r.ok ? \'#a5d6a7\' : \'#ef9a9a\'}">' +
      '      {{r.ok ? "PASS" : "FAIL"}} {{r.name}}: {{r.detail}}</div>' +
      '  </div>' +
      '  <div style="margin-top:6px;font-weight:bold;">Move</div>' +
      '  <button ng-click="run(\'cannonball_debug.teleportToStart()\')">To start</button>' +
      '  <button ng-click="run(\'cannonball_debug.teleportPastStart(100)\')">Past start line</button>' +
      '  <button ng-click="run(\'cannonball_debug.teleportToFinish()\')">To finish</button><br/>' +
      '  Stop # <input type="number" ng-model="f.stop" style="width:40px;"/>' +
      '  <button ng-click="run(\'cannonball_debug.teleportToStop(\' + (f.stop||1) + \')\')">Go</button>' +
      '  Miles <input type="number" ng-model="f.miles" style="width:50px;"/>' +
      '  <button ng-click="run(\'cannonball_debug.teleportAlong(\' + (f.miles||0) + \')\')">Go</button>' +
      '  <div style="margin-top:6px;font-weight:bold;">Clock</div>' +
      '  <button ng-click="run(\'cannonball_debug.skipClock(3600)\')">+1 h</button>' +
      '  <button ng-click="run(\'cannonball_debug.simulateAway(28800)\')">Simulate 8 h closed</button>' +
      '  <div style="margin-top:6px;font-weight:bold;">Force</div>' +
      '  <button ng-click="run(\'cannonball_debug.forceFinish()\')">Finish</button>' +
      '  <button ng-click="run(\'cannonball_debug.endRun()\')">End run</button>' +
      '  <button ng-click="run(\'cannonball_debug.dump()\')">Copy state</button>' +
      '  <div ng-repeat="b in extra" style="display:inline;">' +
      '    <button ng-click="run(b.cmd)">{{b.label}}</button></div>' +
      '</div>',
    replace: true,
    restrict: 'EA',
    link: function (scope) {
      scope.f = { stop: 1, miles: 50 };
      scope.test = null;
      scope.extra = [];
      scope.run = function (cmd) { lua(cmd); };
      scope.$on('CannonballSelfTest', function (event, data) {
        scope.$evalAsync(function () { scope.test = data; });
      });
      scope.$on('CannonballDebugButtons', function (event, data) {
        scope.$evalAsync(function () { scope.extra = data || []; });
      });
      lua('if cannonball_debug.uiButtons then cannonball_debug.uiButtons() end');
    }
  };
}]);
