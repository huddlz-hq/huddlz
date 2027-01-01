@browser_smoke @half_width @half_width_browser
Feature: Lists of huddlz in a window half the screen wide
  Background:
    Given I run a group with an upcoming huddl that has a long name and address

  Scenario: A huddl with a long name and address can be read and managed
    When I open the group's huddlz in a browser
    Then the huddl's name and address can be read in full
    And its Edit and Copy buttons are within reach
    When I open my agenda in a browser
    Then the huddl's name and address can be read in full

  Scenario: A huddl's dot in the month calendar opens its day
    When I open the month of the huddl in a browser
    And I click the huddl's dot
    Then its day opens and lists the huddl
