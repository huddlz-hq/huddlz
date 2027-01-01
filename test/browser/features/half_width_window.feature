@browser_smoke @half_width @half_width_browser
Feature: Lists of huddlz in a window half the screen wide
  Scenario: A huddl with a long name and address can be read and managed
    Given I run a group with an upcoming huddl that has a long name and address
    When I open the group's huddlz in a browser
    Then the huddl can be read, with nothing covering it or cut off
    When I open my agenda in a browser
    Then the huddl can be read, with nothing covering it or cut off
